# hunt.ps1 — varredura paralela: tcp precheck -> quser -> WMI
# ATENCAO: logica dos blocos -Parallel e ThreadJob fica inline (runspace isolation)

function Invoke-ParallelHunt {
    param([string]$Username)

    if (@($script:Servidores).Count -eq 0) {
        Write-DrakeLog "Lista vazia. Carregue os servidores primeiro." -Level WARN
        return @()
    }

    $totalServidores = @($script:Servidores).Count
    $startTime       = Get-Date
    Write-DrakeLog "Iniciando varredura: $totalServidores servidores | Usuario: '$Username'" -Level INFO
    Write-DrakeLog "Precheck=$MAX_PARALLEL_PRECHECK | Quser=$MAX_PARALLEL_QUSER | WMI=$MAX_PARALLEL_WMI" -Level INFO

    # --- fase 0: tcp precheck ---
    Write-Host ""
    Write-Host "  [0/3] Precheck TCP 135 — $totalServidores servidores..." -ForegroundColor Cyan
    Write-Host "        lote paralelo: throttle=$MAX_PARALLEL_PRECHECK" -ForegroundColor DarkGray

    $reachableCandidates = [System.Collections.Concurrent.ConcurrentBag[string]]::new()

    $script:Servidores | ForEach-Object -Parallel {
        $srv   = $_
        $tcpMs = $using:TCP_PRECHECK_MS
        $bag   = $using:reachableCandidates
        $tcp   = $null

        try {
            $tcp = [System.Net.Sockets.TcpClient]::new()
            $ar  = $tcp.BeginConnect($srv, 135, $null, $null)
            $ok  = $ar.AsyncWaitHandle.WaitOne($tcpMs)
            if ($ok) {
                $bag.Add($srv)
            }
        }
        catch {
            $null = $_
        }
        finally {
            if ($null -ne $tcp) {
                try { $tcp.Close() } catch { $null = $_ }
                try { $tcp.Dispose() } catch { $null = $_ }
            }
        }
    } -ThrottleLimit $MAX_PARALLEL_PRECHECK

    $candidates = @($reachableCandidates | Sort-Object -Unique)
    $candidateCount = @($candidates).Count

    Write-Host ""
    Write-Host "  [0/3] Hosts com TCP 135 acessivel: $candidateCount/$totalServidores" -ForegroundColor Cyan
    Write-DrakeLog "[PRECHECK] TCP135 acessiveis=$candidateCount | total=$totalServidores" -Level INFO

    if ($candidateCount -eq 0) {
        Write-DrakeLog "Nenhum host passou no precheck TCP 135." -Level WARN
        return @()
    }

    # --- fase 1: quser ---
    Write-Host ""
    Write-Host "  [1/3] quser /server — $candidateCount servidores..." -ForegroundColor Cyan
    Write-Host "        lote paralelo: throttle=$MAX_PARALLEL_QUSER" -ForegroundColor DarkGray

    $quserSessoes = [System.Collections.Concurrent.ConcurrentBag[hashtable]]::new()
    $quserReach   = [System.Collections.Concurrent.ConcurrentDictionary[string,bool]]::new()

    $quserStats = [System.Collections.Concurrent.ConcurrentDictionary[string,int]]::new()
    $null = $quserStats.TryAdd('timeout', 0)
    $null = $quserStats.TryAdd('rpc_fail', 0)
    $null = $quserStats.TryAdd('access_denied', 0)
    $null = $quserStats.TryAdd('no_session', 0)
    $null = $quserStats.TryAdd('other', 0)

    $candidates | ForEach-Object -Parallel {
        $srv       = $_
        $username  = $using:Username
        $timeoutMs = $using:TIMEOUT_MS
        $sessoes   = $using:quserSessoes
        $reachSet  = $using:quserReach
        $qStats    = $using:quserStats
        $proc      = $null

        try {
            $psi = [System.Diagnostics.ProcessStartInfo]::new()
            $psi.FileName               = 'quser'
            $psi.Arguments              = "/server:$srv"
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError  = $true
            $psi.UseShellExecute        = $false
            $psi.CreateNoWindow         = $true

            $proc = [System.Diagnostics.Process]::Start($psi)
            $so   = $proc.StandardOutput.ReadToEndAsync()
            $se   = $proc.StandardError.ReadToEndAsync()

            $finished = $proc.WaitForExit($timeoutMs)
            if (-not $finished) {
                try { $proc.Kill() } catch { $null = $_ }
                [void]$qStats.AddOrUpdate('timeout', 1, { param($key, $value) $null = $key; $value + 1 })
                return
            }

            [void][System.Threading.Tasks.Task]::WhenAll($so, $se).Wait(2000)
            $stdout = if ($so.IsCompleted -and -not $so.IsFaulted) { $so.Result } else { '' }
            $stderr = if ($se.IsCompleted -and -not $se.IsFaulted) { $se.Result } else { '' }
            $all    = "$stdout $stderr".Trim()

            if ($all -match '(?i)access.denied|logon failure') {
                [void]$qStats.AddOrUpdate('access_denied', 1, { param($key, $value) $null = $key; $value + 1 })
                return
            }

            if ($all -match '(?i)RPC|unavailable|refused|1722|1753|cannot open|failed to open|error opening') {
                [void]$qStats.AddOrUpdate('rpc_fail', 1, { param($key, $value) $null = $key; $value + 1 })
                return
            }

            if ($stdout.Trim().Length -eq 0 -and $all -notmatch '(?i)No User exists|nenhum usuario|no session exists') {
                [void]$qStats.AddOrUpdate('other', 1, { param($key, $value) $null = $key; $value + 1 })
                return
            }

            $null = $reachSet.TryAdd($srv, $true)

            if ($all -match '(?i)No User exists|nenhum usuario|no session exists') {
                [void]$qStats.AddOrUpdate('no_session', 1, { param($key, $value) $null = $key; $value + 1 })
                return
            }

            $lines = $stdout -split "`r?`n" | Select-Object -Skip 1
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

                $cand = $uName
                if ($cand -match '\\') { $cand = $cand.Split('\')[-1] }
                if ($cand -match '@')  { $cand = $cand.Split('@')[0] }

                $target = $username
                if ($target -match '\\') { $target = $target.Split('\')[-1] }
                if ($target -match '@')  { $target = $target.Split('@')[0] }

                if ($cand.ToLowerInvariant() -eq $target.ToLowerInvariant()) {
                    $sessoes.Add(@{
                        Server      = $srv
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
        }
        catch {
            [void]$qStats.AddOrUpdate('other', 1, { param($key, $value) $null = $key; $value + 1 })
        }
        finally {
            if ($null -ne $proc) {
                try { $proc.Dispose() } catch { $null = $_ }
            }
        }
    } -ThrottleLimit $MAX_PARALLEL_QUSER

    $qOk   = $quserReach.Keys.Count
    $qSess = @($quserSessoes).Count

    Write-Host ""
    Write-Host "  [1/3] quser: Acessiveis=$qOk/$candidateCount | Sessoes=$qSess" -ForegroundColor Cyan
    Write-Host "        timeouts=$($quserStats['timeout']) | rpc_fail=$($quserStats['rpc_fail']) | denied=$($quserStats['access_denied']) | no_session=$($quserStats['no_session'])" -ForegroundColor DarkGray
    Write-DrakeLog "[quser] Acessiveis=$qOk | Sessoes=$qSess | timeout=$($quserStats['timeout']) | rpc_fail=$($quserStats['rpc_fail']) | denied=$($quserStats['access_denied']) | no_session=$($quserStats['no_session'])" -Level INFO

    # --- fase 2: WMI com hard timeout por host ---
    Write-Host ""
    Write-Host "  [2/3] WMI em lotes controlados — $candidateCount servidores..." -ForegroundColor Cyan
    Write-Host "        hard-timeout por host: ${WMI_HARD_TIMEOUT_SEC}s | throttle: $MAX_PARALLEL_WMI" -ForegroundColor DarkGray

    Import-Module ThreadJob -ErrorAction SilentlyContinue | Out-Null
    $threadJobAvailable = $null -ne (Get-Command Start-ThreadJob -ErrorAction SilentlyContinue)
    if (-not $threadJobAvailable) {
        Write-DrakeLog "Start-ThreadJob indisponivel. Fase WMI sera ignorada nesta execucao." -Level WARN
    }

    $wmiSessoes = [System.Collections.Generic.List[hashtable]]::new()
    $wmiReach   = [System.Collections.Generic.HashSet[string]]::new()

    $wmiStats = @{
        timeout    = 0
        failed     = 0
        reachable  = 0
        sessions   = 0
        completed  = 0
        done       = 0
    }

    $serverQueue = [System.Collections.Queue]::new()
    foreach ($srv in $candidates) { $serverQueue.Enqueue($srv) }

    $activeJobs = @{}
    $wmiProgressStep = if ($candidateCount -le 20) {
        1
    }
    elseif ($candidateCount -le 100) {
        5
    }
    else {
        [int][Math]::Max(10, [Math]::Ceiling($candidateCount * 0.05))
    }
    $lastWmiProgressShown = 0

    while ($threadJobAvailable -and ($serverQueue.Count -gt 0 -or $activeJobs.Count -gt 0)) {

        while ($serverQueue.Count -gt 0 -and $activeJobs.Count -lt $MAX_PARALLEL_WMI) {
            $srv = [string]$serverQueue.Dequeue()

            $job = Start-ThreadJob -Name "WMI_$srv" -ArgumentList $srv, $Username, $TIMEOUT_WMI_MS, $LOGON_TIPOS -ScriptBlock {
                param($jobServer, $jobUsername, $jobTimeoutWmiMs, $jobLogonTipos)

                $result = [pscustomobject]@{
                    Server    = $jobServer
                    Reachable = $false
                    Sessions  = @()
                    Error     = $null
                }

                $cimSess = $null
                try {
                    $tSec    = [int]([Math]::Ceiling($jobTimeoutWmiMs / 1000))
                    $cimOpt  = New-CimSessionOption -Protocol Dcom
                    $cimSess = New-CimSession -ComputerName $jobServer -SessionOption $cimOpt -OperationTimeoutSec $tSec -ErrorAction Stop

                    $allLO = Get-CimInstance -CimSession $cimSess -ClassName Win32_LoggedOnUser -ErrorAction Stop
                    $allLS = Get-CimInstance -CimSession $cimSess -ClassName Win32_LogonSession -ErrorAction Stop

                    $result.Reachable = $true

                    $sessions = New-Object System.Collections.Generic.List[hashtable]

                    foreach ($lou in $allLO) {
                        $ant   = [string]$lou.Antecedent
                        $dep   = [string]$lou.Dependent
                        $wUser = ''
                        if ($ant -match 'Name="([^"]+)"') { $wUser = $Matches[1] }
                        if (-not $wUser) { continue }

                        $cand = $wUser
                        if ($cand -match '\\') { $cand = $cand.Split('\')[-1] }
                        if ($cand -match '@')  { $cand = $cand.Split('@')[0] }

                        $target = $jobUsername
                        if ($target -match '\\') { $target = $target.Split('\')[-1] }
                        if ($target -match '@')  { $target = $target.Split('@')[0] }

                        if ($cand.ToLowerInvariant() -ne $target.ToLowerInvariant()) { continue }

                        $lId = ''
                        if ($dep -match 'LogonId="([^"]+)"') { $lId = $Matches[1] }
                        if (-not $lId) { continue }

                        $sess = $allLS | Where-Object { [string]$_.LogonId -eq $lId } | Select-Object -First 1
                        if (-not $sess -or $jobLogonTipos -notcontains $sess.LogonType) { continue }

                        $typeStr = switch ($sess.LogonType) {
                            2  { 'Console' }
                            3  { 'Rede' }
                            10 { 'RDP' }
                            12 { 'RDP-Cache' }
                            default { "Type$($sess.LogonType)" }
                        }

                        $tStr = ''
                        try {
                            if ($sess.StartTime) { $tStr = $sess.StartTime.ToString('dd/MM/yyyy HH:mm') }
                        } catch {
                            $null = $_
                        }

                        $sessions.Add(@{
                            Server      = $jobServer
                            Username    = $wUser
                            SessionName = $typeStr
                            SessionId   = $null
                            State       = 'Active'
                            IdleTime    = 'N/A'
                            LogonTime   = $tStr
                            Metodo      = 'WMI'
                            LogonId     = $lId
                        }) | Out-Null
                    }

                    $result.Sessions = @($sessions)
                }
                catch {
                    $result.Error = $_.Exception.Message
                }
                finally {
                    if ($null -ne $cimSess) {
                        try { Remove-CimSession $cimSess -ErrorAction SilentlyContinue } catch { $null = $_ }
                    }
                }

                return $result
            }

            $activeJobs[$job.Id] = @{
                Job    = $job
                Server = $srv
                Start  = Get-Date
            }
        }

        foreach ($jobInfo in @($activeJobs.Values)) {
            $job = $jobInfo.Job
            $age = ((Get-Date) - $jobInfo.Start).TotalSeconds

            if ($job.State -in @('Completed', 'Failed', 'Stopped')) {
                try {
                    $data = Receive-Job -Job $job -ErrorAction SilentlyContinue
                    if ($data) {
                        $wmiStats.completed++

                        if ($data.Reachable) {
                            [void]$wmiReach.Add($data.Server)
                            $wmiStats.reachable++
                        }

                        foreach ($sess in @($data.Sessions)) {
                            $wmiSessoes.Add($sess) | Out-Null
                            $wmiStats.sessions++
                        }

                        if ($data.Error) {
                            $wmiStats.failed++
                        }
                    }
                }
                catch {
                    $wmiStats.failed++
                }

                $wmiStats.done++
                try { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue } catch { $null = $_ }
                $activeJobs.Remove($job.Id) | Out-Null
            }
            elseif ($age -ge $WMI_HARD_TIMEOUT_SEC) {
                # tenta parar graciosamente antes de forcar — finally do job pode nao rodar
                try { Stop-Job -Job $job -ErrorAction SilentlyContinue } catch { $null = $_ }
                try { Wait-Job -Job $job -Timeout 1 -ErrorAction SilentlyContinue | Out-Null } catch { $null = $_ }
                if ($job.State -notin @('Completed', 'Failed', 'Stopped')) {
                    try { Stop-Job -Job $job -Force -ErrorAction SilentlyContinue } catch { $null = $_ }
                    try { Wait-Job -Job $job -Timeout 1 -ErrorAction SilentlyContinue | Out-Null } catch { $null = $_ }
                }
                try { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue } catch { $null = $_ }
                $wmiStats.timeout++
                $wmiStats.done++
                $activeJobs.Remove($job.Id) | Out-Null
            }
        }

        $doneCount = $wmiStats.done
        if ($doneCount -gt 0 -and (($doneCount - $lastWmiProgressShown) -ge $wmiProgressStep -or $doneCount -eq $candidateCount)) {
            Write-Host "    WMI: $doneCount/$candidateCount ($([math]::Round($doneCount/$candidateCount*100))%) | timeouts=$($wmiStats.timeout)" -ForegroundColor DarkGray
            $lastWmiProgressShown = $doneCount
        }

        Start-Sleep -Milliseconds 300
    }

    $wOk   = $wmiReach.Count
    $wSess = @($wmiSessoes).Count

    Write-Host ""
    Write-Host "  [2/3] WMI: Acessiveis=$wOk/$candidateCount | Sessoes=$wSess | timeouts=$($wmiStats.timeout) | failed=$($wmiStats.failed)" -ForegroundColor Cyan
    Write-DrakeLog "[WMI] Acessiveis=$wOk | Sessoes=$wSess | timeout=$($wmiStats.timeout) | failed=$($wmiStats.failed)" -Level INFO

    # --- fase 3: consolida quser + WMI, deduplica ---
    $sessoesFinais = [System.Collections.Generic.List[hashtable]]::new()
    $visto = [System.Collections.Generic.HashSet[string]]::new()

    foreach ($source in @(@($quserSessoes), @($wmiSessoes))) {
        foreach ($s in $source) {
            if ($s.Username -and $s.Server) {
                $key = Get-SessionResultKey -Session $s
                if ($visto.Add($key)) {
                    $sessoesFinais.Add($s) | Out-Null
                }
            }
        }
    }

    $unionReach = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($k in $quserReach.Keys) { [void]$unionReach.Add($k) }
    foreach ($k in $wmiReach)        { [void]$unionReach.Add($k) }

    $totalAcess = $unionReach.Count
    $inacess    = $totalServidores - $totalAcess
    $elapsed    = (Get-Date) - $startTime
    $tempoStr   = "$([math]::Round($elapsed.TotalSeconds,1))s"

    Write-Host ""
    Write-Host "  [3/3] CONSOLIDACAO FINAL" -ForegroundColor Cyan
    Write-Host "  +----------------------------------------------------+" -ForegroundColor Cyan
    Write-Host "  | Tempo total      : $tempoStr" -ForegroundColor White
    Write-Host "  | Total inventario : $totalServidores" -ForegroundColor White
    Write-Host "  | Candidatos TCP   : $candidateCount" -ForegroundColor White
    Write-Host "  | quser acessiveis : $qOk" -ForegroundColor Green
    Write-Host "  | WMI acessiveis   : $wOk" -ForegroundColor Cyan
    Write-Host "  | Acessiveis union : $totalAcess" -ForegroundColor White
    Write-Host "  | Inacessiveis     : $inacess" -ForegroundColor $(if ($inacess -gt 0) { 'Yellow' } else { 'Green' })
    Write-Host "  | Sessoes achadas  : $($sessoesFinais.Count)" -ForegroundColor $(if ($sessoesFinais.Count -gt 0) { 'Green' } else { 'Yellow' })
    Write-Host "  +----------------------------------------------------+" -ForegroundColor Cyan

    Write-DrakeLog "Varredura concluida: tempo=$tempoStr | inventario=$totalServidores | candidatos=$candidateCount | quser=$qOk | WMI=$wOk | union=$totalAcess | inacessiveis=$inacess | sessoes=$($sessoesFinais.Count)" -Level SUCCESS

    foreach ($s in $sessoesFinais) {
        Register-Action -Server $s.Server -User $s.Username -Method $s.Metodo -Success $true -Detail "Sessao detectada" -Action 'hunt_session' -SessionId $s.SessionId -SessionType $s.SessionName -Actor $script:Analyst
    }

    return @($sessoesFinais)
}

function Get-SessoesComCache {
    param([string]$Usuario)

    if ($script:UltimoUsuario -eq $Usuario -and @($script:UltimaVarredura).Count -gt 0 -and $null -ne $script:UltimaVarreduraAt) {
        $cacheAge = (Get-Date) - $script:UltimaVarreduraAt
        $cacheAgeMinutes = [Math]::Round([Math]::Max($cacheAge.TotalMinutes, 0), 1)

        Write-Host "  Resultado anterior disponivel para '$Usuario' (gerado ha $cacheAgeMinutes min)." -ForegroundColor DarkGray
        if ($cacheAge.TotalMinutes -ge $CACHE_STALE_WARNING_MINUTES) {
            Write-Host "  ATENCAO: cache antigo. Revise antes de reutilizar em containment." -ForegroundColor Yellow
        }
        Write-Host "  Reutilizar sem revarrer? (S/N)" -ForegroundColor Yellow
        if ((Read-Host "  ") -match '^[Ss]$') {
            $reuseLevel = if ($cacheAge.TotalMinutes -ge $CACHE_STALE_WARNING_MINUTES) { 'WARN' } else { 'INFO' }
            Write-DrakeLog "Reutilizando cache para '$Usuario' (idade=${cacheAgeMinutes}min)" -Level $reuseLevel
            return @($script:UltimaVarredura)
        }
    }

    $sessoes = Invoke-ParallelHunt -Username $Usuario
    $script:UltimaVarredura = $sessoes
    $script:UltimaVarreduraAt = Get-Date
    $script:UltimoUsuario   = $Usuario
    return @($sessoes)
}
