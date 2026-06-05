# privgroups.ps1 — auditoria de membros em grupos privilegiados
# data de adicao via event log dos DCs: best-effort, N/A nao significa que nao ocorreu
# aninhamento identificado mas cadeia completa nao mapeada

function Get-PrivGroupMembers {
    param(
        [string[]]$GroupNames,
        [string]$Server = $AD_PRIMARY_SERVER
    )

    $resultado = [System.Collections.Generic.List[pscustomobject]]::new()

    foreach ($grupo in $GroupNames) {
        try {
            $diretos = Get-ADGroupMember -Identity $grupo -Server $Server -ErrorAction Stop
            $diretosUsers = @($diretos | Where-Object { $_.objectClass -eq 'user' }) |
                            ForEach-Object { $_.SamAccountName.ToLowerInvariant() }
            $diretosSet = [System.Collections.Generic.HashSet[string]]::new(
                [string[]]@($diretosUsers),
                [System.StringComparer]::OrdinalIgnoreCase
            )

            $todos = Get-ADGroupMember -Identity $grupo -Server $Server -Recursive -ErrorAction Stop |
                     Where-Object { $_.objectClass -eq 'user' }

            foreach ($membro in $todos) {
                try {
                    $adUser = Get-ADUser -Identity $membro.SamAccountName -Server $Server `
                              -Properties DisplayName, Enabled, PasswordNeverExpires, LastLogonDate `
                              -ErrorAction Stop

                    $tipo = if ($diretosSet.Contains($membro.SamAccountName.ToLowerInvariant())) {
                        'Direto'
                    } else {
                        'Aninhado'
                    }

                    $resultado.Add([pscustomobject]@{
                        GrupoPai             = $grupo
                        Usuario              = $adUser.SamAccountName
                        DisplayName          = if ($adUser.DisplayName) { $adUser.DisplayName } else { $adUser.SamAccountName }
                        Enabled              = [bool]$adUser.Enabled
                        PasswordNeverExpires = [bool]$adUser.PasswordNeverExpires
                        LastLogonDate        = $adUser.LastLogonDate
                        MembershipType       = $tipo
                        AdicionadoEm         = $null
                        AdicionadoRecente    = $false
                    })
                }
                catch {
                    Write-DrakeLog "PrivGroups: falha ao obter detalhes de '$($membro.SamAccountName)': $($_.Exception.Message)" -Level WARN
                    continue
                }
            }
        }
        catch {
            Write-DrakeLog "PrivGroups: falha ao consultar grupo '$grupo': $($_.Exception.Message)" -Level WARN
            continue
        }
    }

    return @($resultado)
}

function Get-AllDCAdditionEvents {
    param(
        [int]$LookbackHours
    )

    $eventMap = [System.Collections.Concurrent.ConcurrentDictionary[string,datetime]]::new()

    try {
        $dcs = @(Get-ADDomainController -Filter * -Server $AD_PRIMARY_SERVER -ErrorAction Stop |
                 Select-Object -ExpandProperty HostName)
    }
    catch {
        Write-DrakeLog "PrivGroups: falha ao listar DCs: $($_.Exception.Message)" -Level WARN
        return $eventMap
    }

    if ($dcs.Count -eq 0) {
        Write-DrakeLog "PrivGroups: nenhum DC encontrado." -Level WARN
        return $eventMap
    }

    Write-Host "  Buscando eventos de adição em $($dcs.Count) DC(s)..." -ForegroundColor DarkGray

    $startTime = (Get-Date).AddHours(-$LookbackHours)

    $jobs = @{}
    foreach ($dc in $dcs) {
        $job = Start-Job -ArgumentList $dc, $startTime -ScriptBlock {
            param($jobDC, $jobStartTime)

            $result = [System.Collections.Generic.List[hashtable]]::new()
            try {
                $filter = @{
                    LogName   = 'Security'
                    Id        = @(4728, 4732, 4756)
                    StartTime = $jobStartTime
                }
                $eventos = Get-WinEvent -ComputerName $jobDC -FilterHashtable $filter -ErrorAction Stop

                foreach ($ev in $eventos) {
                    $memberDN  = [string]$ev.Properties[2].Value
                    $groupName = [string]$ev.Properties[6].Value
                    $memberSam = ''

                    if ($memberDN -match '^CN=([^,]+)') {
                        $memberSam = $Matches[1]
                    }

                    if ($memberSam -and $groupName) {
                        $result.Add(@{
                            MemberSam   = $memberSam.ToLowerInvariant()
                            GroupName   = $groupName.ToLowerInvariant()
                            TimeCreated = $ev.TimeCreated
                        })
                    }
                }
            }
            catch {
                # DC inacessível ou sem eventos no período
            }

            return $result
        }
        $jobs[$dc] = $job
    }

    foreach ($dc in $jobs.Keys) {
        $job = $jobs[$dc]
        $completed = Wait-Job -Job $job -Timeout 15
        if (-not $completed) {
            Write-DrakeLog "PrivGroups: timeout ao consultar DC '$dc'" -Level WARN
            Stop-Job -Job $job -ErrorAction SilentlyContinue
        }
        else {
            try {
                $dcResults = Receive-Job -Job $job -ErrorAction SilentlyContinue
                if ($dcResults) {
                    foreach ($entry in $dcResults) {
                        $chave    = "$($entry.MemberSam)|$($entry.GroupName)"
                        $existing = $null
                        if ($eventMap.TryGetValue($chave, [ref]$existing)) {
                            if ($entry.TimeCreated -gt $existing) {
                                $eventMap[$chave] = $entry.TimeCreated
                            }
                        }
                        else {
                            $eventMap.TryAdd($chave, $entry.TimeCreated) | Out-Null
                        }
                    }
                }
            }
            catch {
                Write-DrakeLog "PrivGroups: erro ao processar resultado do DC '$dc': $($_.Exception.Message)" -Level WARN
            }
        }
        Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
    }

    return $eventMap
}

function Get-MemberAdditionDate {
    param(
        [string]$Username,
        [string]$GroupName,
        [System.Collections.Concurrent.ConcurrentDictionary[string,datetime]]$EventMap
    )

    $chave = "$(Normalize-UserValue $Username)|$($GroupName.ToLowerInvariant())"
    $found = $null
    if ($EventMap.TryGetValue($chave, [ref]$found)) {
        return $found
    }
    return $null
}

function Show-PrivGroupsTable {
    param(
        [array]$Membros,
        [switch]$WithEventLog
    )

    if (-not $Membros -or @($Membros).Count -eq 0) {
        Write-Host ""
        Write-Host "  Nenhum membro encontrado." -ForegroundColor Yellow
        Write-Host ""
        return
    }

    Write-Host ""

    if ($WithEventLog) {
        Write-Host "  +--------------------+---------------------+--------+-------+--------+----------------------+" -ForegroundColor DarkCyan
        Write-Host "  | Usuário            | Grupo               | Tipo   | Ativo | Recente| Adicionado em        |" -ForegroundColor DarkCyan
        Write-Host "  +--------------------+---------------------+--------+-------+--------+----------------------+" -ForegroundColor DarkCyan
    } else {
        Write-Host "  +--------------------+---------------------+--------+-------+" -ForegroundColor DarkCyan
        Write-Host "  | Usuário            | Grupo               | Tipo   | Ativo |" -ForegroundColor DarkCyan
        Write-Host "  +--------------------+---------------------+--------+-------+" -ForegroundColor DarkCyan
    }

    foreach ($m in $Membros) {
        $usuarioPad = $m.Usuario.PadRight(18).Substring(0, 18)
        $grupoPad   = $m.GrupoPai.PadRight(19).Substring(0, 19)
        $tipoAbrev  = if ($m.MembershipType -eq 'Direto') { 'Direto' } else { 'Anin..' }
        $tipoPad    = $tipoAbrev.PadRight(6).Substring(0, 6)
        $ativoPad   = (if ($m.Enabled) { 'Sim' } else { 'NÃO' }).PadRight(5).Substring(0, 5)

        $cor = if (-not $m.Enabled) {
            'Red'
        } elseif ($WithEventLog -and $m.AdicionadoRecente) {
            'Yellow'
        } else {
            'White'
        }

        if ($WithEventLog) {
            $recentePad = (if ($m.AdicionadoRecente) { '[!]' } else { '' }).PadRight(6).Substring(0, 6)
            $dataPad    = (if ($m.AdicionadoEm) {
                $m.AdicionadoEm.ToString('yyyy-MM-dd HH:mm')
            } else { 'N/A' }).PadRight(20).Substring(0, 20)

            Write-Host "  | $usuarioPad | $grupoPad | $tipoPad | $ativoPad | $recentePad| $dataPad |" -ForegroundColor $cor
        } else {
            Write-Host "  | $usuarioPad | $grupoPad | $tipoPad | $ativoPad |" -ForegroundColor $cor
        }
    }

    if ($WithEventLog) {
        Write-Host "  +--------------------+---------------------+--------+-------+--------+----------------------+" -ForegroundColor DarkCyan
    } else {
        Write-Host "  +--------------------+---------------------+--------+-------+" -ForegroundColor DarkCyan
    }

    Write-Host ""

    $desativ = @($Membros | Where-Object { -not $_.Enabled }).Count

    if ($WithEventLog) {
        $recentes = @($Membros | Where-Object { $_.AdicionadoRecente }).Count
        if ($recentes -gt 0) {
            Write-Host "  [!] $recentes membro(s) adicionado(s) nas ultimas $($script:PRIV_GROUPS_RECENT_HOURS)h — REVISAR" -ForegroundColor Yellow
        }
    }

    if ($desativ -gt 0) {
        Write-Host "  [W] $desativ conta(s) desabilitada(s) em grupo privilegiado — REVISAR" -ForegroundColor Red
    }

    if ($desativ -eq 0 -and (-not $WithEventLog -or @($Membros | Where-Object { $_.AdicionadoRecente }).Count -eq 0)) {
        Write-Host "  Nenhuma anomalia detectada." -ForegroundColor Green
    }

    Write-Host ""
}

function Save-PrivGroupsToReport {
    param([array]$Membros)

    $script:PrivGroupResults.Clear()
    foreach ($m in $Membros) {
        $script:PrivGroupResults.Add($m)
    }
    Write-DrakeLog "PrivGroups: $($Membros.Count) membros registrados para o relatorio." -Level INFO
}

function Invoke-PrivGroupAudit {
    param(
        [switch]$WithEventLog
    )

    Write-DrakeLog "Iniciando auditoria de grupos privilegiados..." -Level INFO

    if (-not (Ensure-ADModule)) {
        Write-DrakeLog "PrivGroups: modulo AD indisponivel. Auditoria abortada." -Level ERROR
        return
    }

    $allGroups = @(
        @($script:PRIV_GROUPS_BUILTIN) + @($script:PRIV_GROUPS_CUSTOM)
    ) | Where-Object { $_ } | Sort-Object -Unique

    $builtinCount = @($script:PRIV_GROUPS_BUILTIN).Count
    $customCount  = @($script:PRIV_GROUPS_CUSTOM | Where-Object { $_ }).Count

    Write-Host ""
    Write-Host "  Auditando $($allGroups.Count) grupos ($builtinCount built-in + $customCount custom)..." -ForegroundColor Cyan
    Write-Host ""

    $membros = Get-PrivGroupMembers -GroupNames $allGroups

    if (-not $membros -or @($membros).Count -eq 0) {
        Write-Host "  Nenhum membro encontrado nos grupos configurados." -ForegroundColor Yellow
        Write-DrakeLog "PrivGroups: nenhum membro encontrado." -Level WARN
        return
    }

    if ($WithEventLog) {
        $lookbackHours = $script:PRIV_GROUPS_RECENT_HOURS * $script:PRIV_GROUPS_LOOKBACK_MULTIPLIER
        $eventMap = Get-AllDCAdditionEvents -LookbackHours $lookbackHours

        Write-DrakeLog "PrivGroups: $($eventMap.Count) eventos encontrados nos DCs (janela: ${lookbackHours}h)." -Level INFO

        $recentThreshold = (Get-Date).AddHours(-$script:PRIV_GROUPS_RECENT_HOURS)

        foreach ($m in $membros) {
            $addDate = Get-MemberAdditionDate -Username $m.Usuario -GroupName $m.GrupoPai -EventMap $eventMap
            $m.AdicionadoEm      = $addDate
            $m.AdicionadoRecente = ($null -ne $addDate -and $addDate -ge $recentThreshold)
        }
    }
    # sem -WithEventLog: AdicionadoEm=$null e AdicionadoRecente=$false já são os defaults do objeto

    Show-PrivGroupsTable -Membros $membros -WithEventLog:$WithEventLog

    Save-PrivGroupsToReport -Membros $membros

    $modoLog = if ($WithEventLog) { 'com event log' } else { 'sem event log' }
    Write-DrakeLog "Auditoria concluida ($modoLog): $(@($membros).Count) membros | $($allGroups.Count) grupos." -Level SUCCESS
}
