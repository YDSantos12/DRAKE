# kill.ps1 — rwinsta -> logoff -> WMI terminate (fallback agressivo)

function Invoke-SafeWmiTerminateProcesses {
    param(
        [string]$Server,
        [string]$Username
    )

    if (-not $script:AllowProcessTerminateFallback) {
        Write-DrakeLog "[Kill M3] Fallback agressivo desabilitado. Nao sera usado." -Level WARN
        return [pscustomobject]@{
            Invoked     = $false
            Success     = $false
            KilledCount = 0
            Detail      = 'fallback_disabled'
        }
    }

    Write-DrakeLog "[Kill M3] WMI Win32_Process em '$Server' (AGRESSIVO)" -Level WARN

    $cimSess = $null
    try {
        $tSec    = [int]([Math]::Ceiling($TIMEOUT_WMI_MS / 1000))
        $cimOpt  = New-CimSessionOption -Protocol Dcom
        $cimSess = New-CimSession -ComputerName $Server -SessionOption $cimOpt -OperationTimeoutSec $tSec -ErrorAction Stop
        $procs   = Get-CimInstance -CimSession $cimSess -ClassName Win32_Process -ErrorAction Stop

        $killed = 0
        foreach ($p in $procs) {
            try {
                $owner = Invoke-CimMethod -InputObject $p -MethodName GetOwner -ErrorAction SilentlyContinue
                if ($owner -and (Test-StringUserMatch -Candidate ([string]$owner.User) -Target $Username)) {
                    Invoke-CimMethod -InputObject $p -MethodName Terminate -ErrorAction SilentlyContinue | Out-Null
                    $killed++
                }
            }
            catch {
                $null = $_
            }
        }

        if ($killed -gt 0) {
            Write-DrakeLog "Fallback agressivo executado: $killed processo(s) encerrado(s)." -Level SUCCESS
            return [pscustomobject]@{
                Invoked     = $true
                Success     = $true
                KilledCount = $killed
                Detail      = "$killed processo(s) encerrado(s)"
            }
        }

        Write-DrakeLog "[Kill M3] Nenhum processo correspondente encontrado." -Level WARN
        return [pscustomobject]@{
            Invoked     = $true
            Success     = $false
            KilledCount = 0
            Detail      = 'nenhum_processo_correspondente'
        }
    }
    catch {
        Write-DrakeLog "[Kill M3] WMI falhou: $($_.Exception.Message)" -Level WARN
        return [pscustomobject]@{
            Invoked     = $true
            Success     = $false
            KilledCount = 0
            Detail      = $_.Exception.Message
        }
    }
    finally {
        if ($null -ne $cimSess) {
            try { Remove-CimSession $cimSess -ErrorAction SilentlyContinue } catch { Write-DrakeLog "[Kill M3] Falha ao limpar CimSession: $($_.Exception.Message)" -Level DEBUG }
        }
    }
}

function Invoke-KillSession {
    param(
        [string]$Server,
        [string]$Username,
        [string]$SessionId,
        [string]$LogonId,
        [string]$SessionType = ''
    )

    if ($script:DryRun) {
        Write-DrakeLog "[DRY-RUN] Encerraria sessao de '$Username' em '$Server'" -Level WARN
        Register-Action -Server $Server -User $Username -Method 'dry_run' -Success $true -Detail 'Kill simulado' -Action 'kill_session' -SessionId $SessionId -SessionType $SessionType -Actor $script:Analyst
        return $true
    }

    Write-DrakeLog "Kill: '$Username' em '$Server' (SessionId='$SessionId', LogonId='$LogonId')" -Level INFO

    if (-not $SessionId) {
        Write-DrakeLog "Recuperando SessionId via quser em '$Server'..." -Level WARN
        $SessionId = Get-SessionIdViaQuser -Server $Server -Username $Username
        if ($SessionId) {
            Write-DrakeLog "SessionId recuperado: $SessionId" -Level INFO
        }
        elseif ($script:AllowProcessTerminateFallback) {
            Write-DrakeLog "SessionId nao pode ser inferido com seguranca para '$Username' em '$Server'. rwinsta/logoff serao ignorados e o fluxo seguira para o fallback agressivo habilitado." -Level WARN
        }
        else {
            Write-DrakeLog "SessionId nao pode ser inferido com seguranca para '$Username' em '$Server'. Containment sera bloqueado porque o fallback agressivo esta desabilitado." -Level ERROR
        }
    }

    if (-not $SessionId -and -not $script:AllowProcessTerminateFallback) {
        $detail = 'containment bloqueado: SessionId nao identificado com seguranca e fallback agressivo desabilitado'
        Write-ContainmentBlockedWarning -Server $Server -Username $Username
        Write-DrakeLog $detail -Level ERROR
        Register-Action -Server $Server -User $Username -Method 'kill_blocked_no_sessionid' -Success $false -Detail $detail -Action 'kill_session' -SessionId $SessionId -SessionType $SessionType -Actor $script:Analyst
        return $false
    }

    if ($SessionId) {
        Write-DrakeLog "[Kill M1] rwinsta $SessionId /server:$Server" -Level INFO
        try {
            & rwinsta $SessionId /server:$Server 2>&1 | Out-Null
            $confirmation = Confirm-SessionTermination -Server $Server -Username $Username -SessionId $SessionId
            $postCheck = $confirmation.Observation

            if ($confirmation.Confirmed) {
                Write-DrakeLog "SUCESSO via rwinsta ID=$SessionId em '$Server'" -Level SUCCESS
                Register-Action -Server $Server -User $Username -Method 'rwinsta' -Success $true -Detail "Sessao encerrada" -Action 'kill_session' -SessionId $SessionId -SessionType $SessionType -Actor $script:Analyst
                return $true
            }

            if (-not $postCheck.Known) {
                Write-DrakeLog "[Kill M1] rwinsta executado, mas a confirmacao falhou: $($postCheck.Detail)" -Level WARN
            }
            else {
                Write-DrakeLog "[Kill M1] rwinsta executado mas sessao ainda ativa." -Level WARN
            }
        }
        catch {
            Write-DrakeLog "[Kill M1] Excecao: $($_.Exception.Message)" -Level WARN
        }
    }

    if ($SessionId) {
        Write-DrakeLog "[Kill M2] logoff $SessionId /server:$Server" -Level INFO
        try {
            & logoff $SessionId /server:$Server 2>&1 | Out-Null
            $confirmation = Confirm-SessionTermination -Server $Server -Username $Username -SessionId $SessionId
            $postCheck = $confirmation.Observation

            if ($confirmation.Confirmed) {
                Write-DrakeLog "SUCESSO via logoff ID=$SessionId em '$Server'" -Level SUCCESS
                Register-Action -Server $Server -User $Username -Method 'logoff' -Success $true -Detail "Sessao encerrada" -Action 'kill_session' -SessionId $SessionId -SessionType $SessionType -Actor $script:Analyst
                return $true
            }

            if (-not $postCheck.Known) {
                Write-DrakeLog "[Kill M2] logoff executado, mas a confirmacao falhou: $($postCheck.Detail)" -Level WARN
            }
            else {
                Write-DrakeLog "[Kill M2] logoff executado mas sessao ainda ativa." -Level WARN
            }
        }
        catch {
            Write-DrakeLog "[Kill M2] Excecao: $($_.Exception.Message)" -Level WARN
        }
    }

    $aggressiveResult = Invoke-SafeWmiTerminateProcesses -Server $Server -Username $Username
    if ($aggressiveResult.Success) {
        $confirmation = Confirm-SessionTermination -Server $Server -Username $Username -SessionId $SessionId
        $postCheck = $confirmation.Observation

        if ($confirmation.Confirmed) {
            Write-DrakeLog "SUCESSO via fallback agressivo WMI em '$Server'" -Level SUCCESS
            Register-Action -Server $Server -User $Username -Method 'wmi_terminate' -Success $true -Detail $aggressiveResult.Detail -Action 'kill_session' -SessionId $SessionId -SessionType $SessionType -Actor $script:Analyst
            return $true
        }

        if (-not $postCheck.Known) {
            Write-DrakeLog "[Kill M3] Fallback agressivo executado, mas a confirmacao falhou: $($postCheck.Detail)" -Level WARN
            Register-Action -Server $Server -User $Username -Method 'wmi_terminate_unconfirmed' -Success $false -Detail "Fallback agressivo sem confirmacao: $($aggressiveResult.Detail)" -Action 'kill_session' -SessionId $SessionId -SessionType $SessionType -Actor $script:Analyst
            return $false
        }

        Write-DrakeLog "[Kill M3] Fallback agressivo executado, mas o usuario ainda aparece no host." -Level WARN
    }
    elseif ($aggressiveResult.Invoked) {
        Write-DrakeLog "[Kill M3] Sem efeito util: $($aggressiveResult.Detail)" -Level WARN
    }

    Write-DrakeLog "FALHA — Todos os metodos falharam para '$Username' em '$Server'" -Level ERROR
    Register-Action -Server $Server -User $Username -Method 'kill_failed' -Success $false -Detail 'todos os metodos falharam' -Action 'kill_session' -SessionId $SessionId -SessionType $SessionType -Actor $script:Analyst
    return $false
}
