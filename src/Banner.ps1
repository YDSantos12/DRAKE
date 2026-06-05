# banner.ps1 — tela inicial e contexto de incidente

function Truncate-BannerField {
    param(
        [string]$Text,
        [int]$MaxLength
    )
    if ($Text.Length -le $MaxLength) {
        return $Text.PadRight($MaxLength)
    }
    return ($Text.Substring(0, $MaxLength - 3) + '...').PadRight($MaxLength)
}

function Get-ConfiguredAdGroupsText {
    return ($AD_GROUP_SERVIDORES | ForEach-Object {
        "$($_.Nome)@$($_.Server)"
    }) -join ', '
}

function Write-Banner {
    Clear-Host
    Write-Host ""

    $dragon = @'
                                              /===-_---~~~~~~~~~------____
                                             |===-~___                _,-'
                  -==\\                         //~~\\   ~~~~---.___.-~~
              ______-==|                         | |  \\           _-~`
        __--~~~  ,-/-==\\                        | |   `\        ,'
     _-~       /'    |  \\                      / /      \      /
   .'        /       |   \\                   /' /        \   /'
  /  ____  /         |    \\.__/-~~ ~ \ _ _/'  /          \/
 /-'~    ~~~~~---__  |     ~-/~         ( )   /'        _--~`
                   \_|      /        _) | ;  ),   __--~~
                     '~~--_/      _-~/- |/ \   '-~ \
                    {\__--_/}    / \\_>-|)<__\      \
                    /'   (_/  _-~  | |__>--<__|      |
                   |   _/) )-~     | |__>--<__|      |
                   / /~ ,_/       / /__>---<__/      |
                  o-o _//        /-~_>---<__-~      /
                  (^(~          /~_>---<__-      _-~
                 ,/|           /__>--<__/     _-~
              ,//('(          |__>--<__|     /
             ( ( '))          |__>--<__|    |
          `-)) )) (           |__>--<__|    |
         ,/,'//( (             \__>--<__\    \
       ,( ( ((, ))              ~-__>--<_~-_  ~--____---~
     `~/  )` ) ,/|                 ~-_~>--<_/-__       __-~
   ._-~//( )/ )) `                    ~~-'_/_/ /~~~~~~~__--~
    ;'( ')/ ,)(                              ~~~~~~~~~~
   ' ') '( (/
     '   '  `
'@

    $drakeAscii = @'

    ██████╗ ██████╗  █████╗ ██╗  ██╗███████╗
    ██╔══██╗██╔══██╗██╔══██╗██║ ██╔╝██╔════╝
    ██║  ██║██████╔╝███████║█████╔╝ █████╗
    ██║  ██║██╔══██╗██╔══██║██╔═██╗ ██╔══╝
    ██████╔╝██║  ██║██║  ██║██║  ██╗███████╗
    ╚═════╝ ╚═╝  ╚═╝╚═╝  ╚═╝╚═╝  ╚═╝╚══════╝

'@

    $drakeAscii -split "`r?`n" | ForEach-Object {
        Write-Host $_ -ForegroundColor Red
    }

    $dragon -split "`r?`n" | ForEach-Object {
        if ($_ -match 'o-o|__>--<__|\\__>--<__|~~~~|===') {
            Write-Host $_ -ForegroundColor Red
        }
        elseif ($_ -match "^\s*$") {
            Write-Host ""
        }
        else {
            Write-Host $_ -ForegroundColor DarkGray
        }
    }

    Write-Host ""
    Write-Host "                   [ DETECT | CONTAIN | ERADICATE | RECOVER ]" -ForegroundColor Red
    Write-Host ""
    Write-Host "  +========================================================================+" -ForegroundColor Green
    Write-Host ("  |  DRAKE  --  Hunt & Kill Session Tool v{0,-31}|" -f $SCRIPT_VER) -ForegroundColor Green
    Write-Host "  |  Hunt      : quser /server  ->  WMI CimSession                      |" -ForegroundColor DarkGray
    Write-Host "  |  Kill      : rwinsta  ->  logoff  ->  WMI (opcional)                |" -ForegroundColor DarkGray
    $gruposText     = Truncate-BannerField -Text (Get-ConfiguredAdGroupsText) -MaxLength 53
    $servidoresText = Truncate-BannerField -Text "$($script:Servidores.Count) carregados" -MaxLength 53
    Write-Host ("  |  [*] Grupos AD  : {0}|" -f $gruposText) -ForegroundColor DarkGray
    Write-Host ("  |  [*] Servidores : {0}|" -f $servidoresText) -ForegroundColor DarkGray
    Write-Host "  |                                                        by YDSantos   |" -ForegroundColor DarkGray
    Write-Host "  +========================================================================+" -ForegroundColor Green
    Write-Host ""

    if ($script:IncidentId) { Write-Host "  Incident ID : $script:IncidentId" -ForegroundColor DarkGray }
    if ($script:Analyst)    { Write-Host "  Analyst     : $script:Analyst" -ForegroundColor DarkGray }
    if ($script:Reason)     { Write-Host "  Reason      : $script:Reason" -ForegroundColor DarkGray }
    if ($script:IncidentId -or $script:Analyst -or $script:Reason) { Write-Host "" }

    if ($script:DryRun) {
        Write-Host "  *** DRY-RUN ATIVO — nenhuma alteracao sera aplicada ***" -ForegroundColor Yellow
        Write-Host ""
    }

    if ($script:AllowProcessTerminateFallback) {
        Write-Host "  *** FALLBACK WMI AGRESSIVO ATIVO — terminate de processos habilitado ***" -ForegroundColor Yellow
        Write-Host ""
    }

    Write-Host "  Log TXT  : $script:LOG_FILE" -ForegroundColor DarkGray
    Write-Host "  Report JS: $script:JSON_FILE" -ForegroundColor DarkGray
    Write-Host "  Report HT: $script:HTML_FILE" -ForegroundColor DarkGray
    Write-Host ""
}

function Prompt-IncidentContext {
    Write-Banner
    Write-Section "CONTEXTO DO INCIDENTE"

    Write-Host "  Incident ID (Enter para vazio):" -ForegroundColor White
    $script:IncidentId = Convert-ToSafeLogText ((Read-Host "  IncidentId").Trim())

    Write-Host "  Analyst (Enter = usuario atual):" -ForegroundColor White
    $analyst = (Read-Host "  Analyst").Trim()
    $script:Analyst = if ($analyst) { Convert-ToSafeLogText $analyst } else { Convert-ToSafeLogText "$env:USERNAME" }

    Write-Host "  Reason / Motivo (Enter para vazio):" -ForegroundColor White
    $script:Reason = Convert-ToSafeLogText ((Read-Host "  Reason").Trim())

    Write-DrakeLog "Contexto definido: IncidentId='$($script:IncidentId)' Analyst='$($script:Analyst)' Reason='$($script:Reason)'" -Level INFO
    Pause-Menu
}
