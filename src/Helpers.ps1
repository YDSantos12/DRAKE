# helpers.ps1 — utilitários, parsing de quser, tcp check, init de pastas

function Convert-ToSafeLogText {
    param([AllowNull()][string]$Text)

    if ($null -eq $Text) { return '' }

    $safe = $Text -replace '\r\n|\r|\n', ' '
    $safe = $safe -replace '\s{2,}', ' '
    return $safe.Trim()
}

function Normalize-UserValue {
    param([string]$Value)
    if (-not $Value) { return '' }

    $v = $Value.Trim()
    if ($v -match '\\') { $v = $v.Split('\')[-1] }
    if ($v -match '@')  { $v = $v.Split('@')[0] }
    return $v.ToLowerInvariant()
}

function Test-StringUserMatch {
    param(
        [string]$Candidate,
        [string]$Target
    )

    $c = Normalize-UserValue $Candidate
    $t = Normalize-UserValue $Target
    return ($c -ne '' -and $t -ne '' -and $c -eq $t)
}

function Test-TcpPort {
    param(
        [string]$ComputerName,
        [int]$Port,
        [int]$TimeoutMs = 1500
    )

    $tcp = $null
    try {
        $tcp = [System.Net.Sockets.TcpClient]::new()
        $ar  = $tcp.BeginConnect($ComputerName, $Port, $null, $null)
        return $ar.AsyncWaitHandle.WaitOne($TimeoutMs)
    }
    catch {
        return $false
    }
    finally {
        if ($null -ne $tcp) {
            try { $tcp.Close() } catch { $null = $_ }
            try { $tcp.Dispose() } catch { $null = $_ }
        }
    }
}

function Ensure-ADModule {
    $candidates = @(
        "$env:SystemRoot\System32\WindowsPowerShell\v1.0\Modules\ActiveDirectory\ActiveDirectory.psd1",
        "ActiveDirectory"
    )

    foreach ($candidate in $candidates) {
        try {
            Import-Module $candidate -ErrorAction Stop
            return $true
        }
        catch {
            $null = $_
        }
    }

    Write-DrakeLog "Modulo ActiveDirectory nao encontrado." -Level ERROR
    Write-DrakeLog "Instale o RSAT AD PowerShell antes de continuar." -Level ERROR
    return $false
}

function Read-QuserRaw {
    param(
        [string]$Server,
        [int]$TimeoutMs = $QUSER_TIMEOUT_MS
    )

    $proc = $null
    try {
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName               = 'quser'
        $psi.Arguments              = "/server:$Server"
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError  = $true
        $psi.UseShellExecute        = $false
        $psi.CreateNoWindow         = $true

        $proc = [System.Diagnostics.Process]::Start($psi)
        $so   = $proc.StandardOutput.ReadToEndAsync()
        $se   = $proc.StandardError.ReadToEndAsync()

        $finished = $proc.WaitForExit($TimeoutMs)
        if (-not $finished) {
            try { $proc.Kill() } catch { $null = $_ }
            try { $proc.Dispose() } catch { $null = $_ }
            return [pscustomobject]@{
                Success   = $false
                Reachable = $false
                StdOut    = ''
                StdErr    = 'TIMEOUT'
                Combined  = 'TIMEOUT'
            }
        }

        [void][System.Threading.Tasks.Task]::WhenAll($so, $se).Wait(2000)
        $stdout = if ($so.IsCompleted -and -not $so.IsFaulted) { $so.Result } else { '' }
        $stderr = if ($se.IsCompleted -and -not $se.IsFaulted) { $se.Result } else { '' }
        $all    = "$stdout $stderr".Trim()

        $unreachablePattern = '(?i)RPC|unavailable|refused|1722|1753|cannot open|failed to open|error opening|access.denied|logon failure|TIMEOUT'
        $reachable = $true
        if ($all -match $unreachablePattern) { $reachable = $false }

        return [pscustomobject]@{
            Success   = $true
            Reachable = $reachable
            StdOut    = $stdout
            StdErr    = $stderr
            Combined  = $all
        }
    }
    catch {
        return [pscustomobject]@{
            Success   = $false
            Reachable = $false
            StdOut    = ''
            StdErr    = $_.Exception.Message
            Combined  = $_.Exception.Message
        }
    }
    finally {
        if ($null -ne $proc) {
            try { $proc.Dispose() } catch { $null = $_ }
        }
    }
}

function Parse-QuserSessions {
    param(
        [string]$Server,
        [string]$TargetUser,
        [string]$RawText
    )

    $result = [System.Collections.Generic.List[hashtable]]::new()
    if (-not $RawText) { return @($result) }

    $lines = $RawText -split "`r?`n" | Select-Object -Skip 1
    foreach ($line in $lines) {
        $l = $line.Trim()
        if (-not $l) { continue }

        $uName = ''
        $sName = ''
        $sId   = ''
        $st    = ''
        $idle  = ''
        $logon = ''

        if ($l -match '^\s*>?(\S+)\s+(\S+)\s+(\d+)\s+(\S+)\s+(\S+)\s+(.+)$') {
            $uName = $Matches[1].TrimStart('>')
            $sName = $Matches[2]
            $sId   = $Matches[3]
            $st    = $Matches[4]
            $idle  = $Matches[5]
            $logon = $Matches[6].Trim()
        }
        elseif ($l -match '^\s*>?(\S+)\s+(\d+)\s+(\S+)\s+(\S+)\s+(.+)$') {
            $uName = $Matches[1].TrimStart('>')
            $sName = 'Desconectado'
            $sId   = $Matches[2]
            $st    = $Matches[3]
            $idle  = $Matches[4]
            $logon = $Matches[5].Trim()
        }
        else {
            continue
        }

        if (Test-StringUserMatch -Candidate $uName -Target $TargetUser) {
            $result.Add(@{
                Server      = $Server
                Username    = $uName
                SessionName = $sName
                SessionId   = $sId
                State       = $st
                IdleTime    = $idle
                LogonTime   = $logon
                Metodo      = 'quser'
                LogonId     = $null
            }) | Out-Null
        }
    }

    return @($result)
}

function Get-SessionIdViaQuser {
    param(
        [string]$Server,
        [string]$Username
    )

    $raw = Read-QuserRaw -Server $Server -TimeoutMs $QUSER_TIMEOUT_MS
    if (-not $raw.Success -or -not $raw.Reachable) { return $null }

    $sessions = Parse-QuserSessions -Server $Server -TargetUser $Username -RawText $raw.StdOut
    $sessionMatches = @($sessions | Where-Object { $_.SessionId })

    if ($sessionMatches.Count -eq 1) {
        return [string]$sessionMatches[0].SessionId
    }

    if ($sessionMatches.Count -gt 1) {
        Write-DrakeLog "Multiplas sessoes encontradas para '$Username' em '$Server'. SessionId nao sera inferido automaticamente." -Level WARN
    }

    return $null
}

function Get-SessionObservation {
    param(
        [string]$Server,
        [string]$Username,
        [string]$SessionId
    )

    $raw = Read-QuserRaw -Server $Server -TimeoutMs $QUSER_TIMEOUT_MS
    if (-not $raw.Success) {
        return [pscustomobject]@{
            Known     = $false
            Exists    = $null
            Reachable = $false
            Detail    = "quser_failed: $($raw.StdErr)"
        }
    }

    if (-not $raw.Reachable) {
        return [pscustomobject]@{
            Known     = $false
            Exists    = $null
            Reachable = $false
            Detail    = "host_unreachable: $($raw.Combined)"
        }
    }

    $sessions = Parse-QuserSessions -Server $Server -TargetUser $Username -RawText $raw.StdOut

    if ($SessionId) {
        $exists = [bool]($sessions | Where-Object { [string]$_.SessionId -eq [string]$SessionId } | Select-Object -First 1)
        return [pscustomobject]@{
            Known     = $true
            Exists    = $exists
            Reachable = $true
            Detail    = $(if ($exists) { 'session_still_present' } else { 'session_not_present' })
        }
    }

    $exists = [bool]($sessions | Select-Object -First 1)
    return [pscustomobject]@{
        Known     = $true
        Exists    = $exists
        Reachable = $true
        Detail    = $(if ($exists) { 'user_still_present' } else { 'user_not_present' })
    }
}

function Get-SessionResultKey {
    param([hashtable]$Session)

    $serverKey = ([string]$Session.Server).Trim().ToLowerInvariant()
    $userKey   = Normalize-UserValue ([string]$Session.Username)

    if ($Session.SessionId) {
        return "{0}|{1}|sid|{2}" -f $serverKey, $userKey, ([string]$Session.SessionId).Trim()
    }

    if ($Session.LogonId) {
        return "{0}|{1}|logon|{2}" -f $serverKey, $userKey, ([string]$Session.LogonId).Trim()
    }

    $fallbackParts = @(
        ([string]$Session.Metodo).Trim().ToLowerInvariant(),
        ([string]$Session.SessionName).Trim().ToLowerInvariant(),
        ([string]$Session.State).Trim().ToLowerInvariant(),
        ([string]$Session.LogonTime).Trim().ToLowerInvariant()
    )

    return "{0}|{1}|fallback|{2}" -f $serverKey, $userKey, ($fallbackParts -join '|')
}

function Confirm-SessionTermination {
    param(
        [string]$Server,
        [string]$Username,
        [string]$SessionId,
        [int]$MaxAttempts = $POST_KILL_CONFIRM_RETRIES,
        [int]$InitialDelayMs = $POST_KILL_CONFIRM_INITIAL_DELAY_MS,
        [int]$BackoffMs = $POST_KILL_CONFIRM_BACKOFF_MS
    )

    $lastObservation = [pscustomobject]@{
        Known     = $false
        Exists    = $null
        Reachable = $false
        Detail    = 'not_checked'
    }

    $delayMs = $InitialDelayMs

    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        Start-Sleep -Milliseconds $delayMs
        $lastObservation = Get-SessionObservation -Server $Server -Username $Username -SessionId $SessionId

        if ($lastObservation.Known -and -not $lastObservation.Exists) {
            return [pscustomobject]@{
                Confirmed   = $true
                AttemptCount = $attempt
                Observation = $lastObservation
            }
        }

        if ($attempt -lt $MaxAttempts) {
            $delayMs += $BackoffMs
        }
    }

    return [pscustomobject]@{
        Confirmed    = $false
        AttemptCount = $MaxAttempts
        Observation  = $lastObservation
    }
}

function Write-ContainmentBlockedWarning {
    param(
        [string]$Server,
        [string]$Username
    )

    Write-Host ""
    Write-Host "  !!! CONTAINMENT BLOQUEADO !!!" -ForegroundColor White -BackgroundColor DarkRed
    Write-Host "  Usuario  : $Username" -ForegroundColor Red
    Write-Host "  Servidor : $Server" -ForegroundColor Red
    Write-Host "  Motivo   : SessionId indisponivel e fallback agressivo desativado." -ForegroundColor Yellow
    Write-Host "  Acao     : habilite o fallback agressivo WMI ou investigue a sessao manualmente." -ForegroundColor Yellow
    Write-Host ""
}

function Ensure-BaseFolders {
    foreach ($dir in @($BASE_DIR, $LOG_BASE_DIR, $REPORT_BASE_DIR)) {
        if (-not (Test-Path $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
    }
}

function Init-Logging {
    Ensure-BaseFolders

    $script:LOG_FILE  = Join-Path $LOG_BASE_DIR    "drake_$TIMESTAMP_RUN.log"
    $script:JSON_FILE = Join-Path $REPORT_BASE_DIR "drake_$TIMESTAMP_RUN.json"
    $script:HTML_FILE = Join-Path $REPORT_BASE_DIR "drake_$TIMESTAMP_RUN.html"

@"
================================================================================
  DRAKE - Hunt & Kill Session Tool v$SCRIPT_VER
  Inicio     : $(Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
  Executor   : $env:USERDOMAIN\$env:USERNAME @ $env:COMPUTERNAME
  Grupos AD  : $(Get-ConfiguredAdGroupsText)
  Hunt       : quser -> WMI
  Kill       : rwinsta -> logoff -> WMI (opcional)
================================================================================
"@ | Out-File -FilePath $script:LOG_FILE -Encoding UTF8 -Append
}
