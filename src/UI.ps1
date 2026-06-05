# ui.ps1 — menus, tabelas de sessao, fluxos de hunt/kill

function Ask-UserTarget {
    Write-Host "  Usuario alvo:" -ForegroundColor White
    $user = Read-Host "  Usuario"
    if (-not $user) {
        Write-Host "  Usuario nao pode ser vazio." -ForegroundColor Red
        return $null
    }
    return $user.Trim()
}

function Show-SessionsTable {
    param([array]$Sessoes)

    if (-not $Sessoes -or @($Sessoes).Count -eq 0) {
        Write-Host ""
        Write-Host "  Nenhuma sessao encontrada." -ForegroundColor Yellow
        Write-Host ""
        return
    }

    Write-Host ""
    Write-Host "  +-----+----------------------+----+------------------+----------+--------+--------------------+" -ForegroundColor DarkCyan
    Write-Host "  | #   | Servidor             | ID | Tipo             | Estado   | Metodo | Logon              |" -ForegroundColor DarkCyan
    Write-Host "  +-----+----------------------+----+------------------+----------+--------+--------------------+" -ForegroundColor DarkCyan

    $i = 1
    foreach ($s in $Sessoes) {
        $numPad   = $i.ToString().PadLeft(3)
        $srvPad   = ([string]$s.Server).PadRight(20).Substring(0,20)
        $idPad    = ([string]$(if ($s.SessionId) { $s.SessionId } else { '-' })).PadRight(2).Substring(0,2)
        $sessPad  = ([string]$s.SessionName).PadRight(16).Substring(0,16)
        $statePad = ([string]$s.State).PadRight(8).Substring(0,8)
        $metPad   = ([string]$s.Metodo).PadRight(6).Substring(0,6)
        $logonPad = ([string]$s.LogonTime).PadRight(18).Substring(0,18)
        $corMet   = if ($s.Metodo -eq 'quser') { 'Green' } else { 'Cyan' }

        Write-Host "  | $numPad | $srvPad | $idPad | $sessPad | $statePad | " -NoNewline -ForegroundColor White
        Write-Host "$metPad" -NoNewline -ForegroundColor $corMet
        Write-Host " | $logonPad |" -ForegroundColor White
        $i++
    }

    Write-Host "  +-----+----------------------+----+------------------+----------+--------+--------------------+" -ForegroundColor DarkCyan
    Write-Host ""
}

function Menu-LoadAD {
    Write-Banner
    Write-Section "CARREGAR SERVIDORES DOS GRUPOS AD"
    if (Load-ServersFromAD) {
        Write-Host "  $($script:Servidores.Count) servidores carregados!" -ForegroundColor Green
    }
    Pause-Menu
}

function Menu-LoadFile {
    Write-Banner
    Write-Section "CARREGAR SERVIDORES DE ARQUIVO"
    Write-Host "  Caminho do arquivo .txt:" -ForegroundColor White
    $path = Read-Host "  Arquivo"
    if ($path) {
        if (Load-ServersFromFile -FilePath $path) {
            Write-Host "  $($script:Servidores.Count) servidores carregados!" -ForegroundColor Green
        }
    }
    Pause-Menu
}

function Menu-HuntOnly {
    Write-Banner
    Write-Section "BUSCAR SESSOES"
    $user = Ask-UserTarget
    if (-not $user) { Pause-Menu; return }

    $sessoes = Get-SessoesComCache -Usuario $user
    Show-SessionsTable -Sessoes $sessoes

    Write-Host "  Deseja gerar relatorio HTML agora? (S/N)" -ForegroundColor Yellow
    if ((Read-Host "  ") -match '^[Ss]$') {
        Save-AllReports
    }

    Pause-Menu
}

function Menu-HuntAndKill {
    Write-Banner
    Write-Section "BUSCAR E DERRUBAR SESSOES"
    $user = Ask-UserTarget
    if (-not $user) { Pause-Menu; return }

    $sessoes = Get-SessoesComCache -Usuario $user
    Show-SessionsTable -Sessoes $sessoes

    if (@($sessoes).Count -eq 0) {
        Pause-Menu
        return
    }

    Write-Host "  Confirmar derrubada das sessoes encontradas? (S/N)" -ForegroundColor Yellow
    if ((Read-Host "  ") -notmatch '^[Ss]$') {
        Write-Host "  Operacao cancelada." -ForegroundColor DarkGray
        Pause-Menu
        return
    }

    foreach ($s in $sessoes) {
        Invoke-KillSession -Server $s.Server -Username $s.Username -SessionId $s.SessionId -LogonId $s.LogonId -SessionType $s.SessionName | Out-Null
    }

    Write-Host "  Deseja gerar relatorios (JSON + HTML) agora? (S/N)" -ForegroundColor Yellow
    if ((Read-Host "  ") -match '^[Ss]$') {
        Save-AllReports
    }

    Pause-Menu
}

function Menu-IRMode {
    Write-Banner
    Write-Section "IR MODE — HUNT + CONTAIN"

    $user = Ask-UserTarget
    if (-not $user) { Pause-Menu; return }

    Write-Host "  Modo IR vai buscar sessoes e derrubar tudo que for encontrado." -ForegroundColor Yellow
    Write-Host "  Confirmar? (S/N)" -ForegroundColor Yellow
    if ((Read-Host "  ") -notmatch '^[Ss]$') {
        Write-Host "  Operacao cancelada." -ForegroundColor DarkGray
        Pause-Menu
        return
    }

    $sessoes = Invoke-ParallelHunt -Username $user
    $script:UltimaVarredura = $sessoes
    $script:UltimaVarreduraAt = Get-Date
    $script:UltimoUsuario   = $user

    Show-SessionsTable -Sessoes $sessoes

    if (@($sessoes).Count -eq 0) {
        Write-Host "  Nenhuma sessao para conter." -ForegroundColor Yellow
        Write-Host "  Deseja gerar relatorio HTML mesmo assim? (S/N)" -ForegroundColor Yellow
        if ((Read-Host "  ") -match '^[Ss]$') {
            Save-AllReports
        }
        Pause-Menu
        return
    }

    foreach ($s in $sessoes) {
        Invoke-KillSession -Server $s.Server -Username $s.Username -SessionId $s.SessionId -LogonId $s.LogonId -SessionType $s.SessionName | Out-Null
    }

    Save-AllReports
    Pause-Menu
}

function Menu-ShowReport {
    Write-Banner
    Write-Section "RELATORIO DESTA SESSAO"

    if ($script:ActionResults.Count -eq 0) {
        Write-Host "  Nenhuma acao executada ainda nesta sessao." -ForegroundColor DarkGray
        Pause-Menu
        return
    }

    $ok   = @($script:ActionResults | Where-Object { $_['success'] }).Count
    $fail = @($script:ActionResults | Where-Object { -not $_['success'] }).Count

    Write-Host "  Total de acoes : $($script:ActionResults.Count)" -ForegroundColor White
    Write-Host "  Sucessos       : $ok" -ForegroundColor Green
    Write-Host "  Falhas         : $fail" -ForegroundColor $(if ($fail -gt 0) { 'Red' } else { 'Green' })
    Write-Host ""
    Write-Host "  TXT  : $script:LOG_FILE" -ForegroundColor DarkGray
    Write-Host "  JSON : $script:JSON_FILE" -ForegroundColor DarkGray
    Write-Host "  HTML : $script:HTML_FILE" -ForegroundColor DarkGray
    Write-Host ""

    foreach ($r in ($script:ActionResults | Select-Object -Last 12)) {
        $status = if ($r['success']) { '[OK]  ' } else { '[FAIL]' }
        $color  = if ($r['success']) { 'Green' } else { 'Red' }
        Write-Host "  $status $($r['timestamp']) | $($r['server']) | $($r['user']) | $($r['method']) | $($r['action'])" -ForegroundColor $color
    }

    Write-Host ""
    Write-Host "  Abrir HTML agora? (S/N)" -ForegroundColor Yellow
    if ((Read-Host "  ") -match '^[Ss]$') {
        Save-AllReports
    }

    Pause-Menu
}

function Show-MainMenu {
    Write-Banner
    Write-Host "  MENU PRINCIPAL" -ForegroundColor White
    Write-Host "  -------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host "  --- Setup ---" -ForegroundColor DarkGray
    Write-Host "  [1]  Definir contexto do incidente" -ForegroundColor Cyan
    Write-Host "  [2]  Carregar servidores dos grupos AD" -ForegroundColor Cyan
    Write-Host "  [3]  Carregar servidores de arquivo .txt" -ForegroundColor Cyan
    Write-Host "  [4]  Recarregar lista do AD" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  --- Hunt & Kill ---" -ForegroundColor DarkGray
    Write-Host "  [5]  Buscar sessoes de um usuario (so lista)" -ForegroundColor White
    Write-Host "  [6]  Buscar e DERRUBAR sessoes de um usuario" -ForegroundColor Red
    Write-Host "  [7]  IR MODE — buscar e conter em sequencia" -ForegroundColor Red
    Write-Host "  [8]  Grupos privilegiados — estado atual" -ForegroundColor Magenta
    Write-Host "  [9]  Grupos privilegiados — estado atual + historico (requer acesso ao Event Log dos DCs)" -ForegroundColor Magenta
    Write-Host ""
    Write-Host "  --- Reports ---" -ForegroundColor DarkGray
    Write-Host "  [R]  Ver relatorio desta sessao" -ForegroundColor DarkGray
    Write-Host "  [H]  Gerar HTML agora" -ForegroundColor DarkGray
    Write-Host ""
    Write-Host "  -------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host "  [D]  Alternar Dry-Run" -ForegroundColor DarkGray
    Write-Host "  [F]  Alternar fallback agressivo WMI (process terminate)" -ForegroundColor DarkGray
    Write-Host "  [S]  Salvar relatorios e sair" -ForegroundColor DarkGray
    Write-Host "  [0]  Sair" -ForegroundColor DarkGray
    Write-Host ""
    Write-Host "  Escolha: " -ForegroundColor White -NoNewline
    return Read-Host
}

function Menu-PrivGroups {
    Write-Banner
    Write-Section "GRUPOS PRIVILEGIADOS — ESTADO ATUAL"
    Invoke-PrivGroupAudit
    Pause-Menu
}

function Menu-PrivGroupsWithLog {
    Write-Banner
    Write-Section "GRUPOS PRIVILEGIADOS — ESTADO ATUAL + HISTORICO"
    Write-Host "  Requer acesso de leitura ao Security Event Log dos DCs." -ForegroundColor DarkGray
    Write-Host ""
    Invoke-PrivGroupAudit -WithEventLog
    Pause-Menu
}
