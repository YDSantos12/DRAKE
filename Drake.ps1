#Requires -Version 7.0
<#
.SYNOPSIS
    DRAKE - Hunt & Kill Session Tool

.DESCRIPTION
    Ferramenta de CSIRT / Incident Response para hunt e containment
    de sessões ativas em ambiente AD on-premises.

    Para configurar o ambiente, copie Config.example.ps1 para src/Config.ps1
    e preencha os valores da sua infraestrutura.

    Hunt  : quser /server → WMI CimSession
    Kill  : rwinsta → logoff → WMI Win32_Process (opcional)

.NOTES
    PS 7+, RSAT AD module
    rodar com conta que tenha acesso de leitura aos servidores-alvo
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

$srcPath = Join-Path $PSScriptRoot 'src'
$configFile = Join-Path $srcPath 'Config.ps1'

if (-not (Test-Path $configFile)) {
    Write-Host ""
    Write-Host "  [ERRO] src/Config.ps1 nao encontrado." -ForegroundColor Red
    Write-Host "  Copie Config.example.ps1 para src/Config.ps1 e preencha os valores." -ForegroundColor Yellow
    Write-Host ""
    exit 1
}

. "$PSScriptRoot\src\Config.ps1"
. "$PSScriptRoot\src\Logging.ps1"
. "$PSScriptRoot\src\Banner.ps1"
. "$PSScriptRoot\src\Helpers.ps1"
. "$PSScriptRoot\src\AD.ps1"
. "$PSScriptRoot\src\Hunt.ps1"
. "$PSScriptRoot\src\Kill.ps1"
. "$PSScriptRoot\src\Reports.ps1"
. "$PSScriptRoot\src\PrivGroups.ps1"
. "$PSScriptRoot\src\UI.ps1"

Init-Logging

Write-Host "  Carregando servidores dos grupos AD..." -ForegroundColor DarkGray
Load-ServersFromAD | Out-Null

$running = $true
while ($running) {
    $choice = Show-MainMenu

    switch ($choice.Trim().ToUpper()) {
        '1' { Prompt-IncidentContext }
        '2' { Menu-LoadAD }
        '3' { Menu-LoadFile }
        '4' {
            Write-Banner
            Write-Section "RECARREGAR LISTA DO AD"
            if (Load-ServersFromAD) {
                Write-Host "  $($script:Servidores.Count) servidores recarregados!" -ForegroundColor Green
            }
            Pause-Menu
        }
        '5' { Menu-HuntOnly }
        '6' { Menu-HuntAndKill }
        '7' { Menu-IRMode }
        '8' { Menu-PrivGroups }
        '9' { Menu-PrivGroupsWithLog }
        'R' { Menu-ShowReport }
        'H' {
            Save-AllReports
            Pause-Menu
        }
        'D' {
            $script:DryRun = -not $script:DryRun
            $status = if ($script:DryRun) { 'ATIVADO' } else { 'DESATIVADO' }
            Write-Host "  Dry-Run $status." -ForegroundColor Yellow
            Start-Sleep -Seconds 1
        }
        'F' {
            $script:AllowProcessTerminateFallback = -not $script:AllowProcessTerminateFallback
            $status = if ($script:AllowProcessTerminateFallback) { 'ATIVADO' } else { 'DESATIVADO' }
            Write-Host "  Fallback agressivo WMI $status." -ForegroundColor Yellow
            Start-Sleep -Seconds 1
        }
        'S' {
            Save-AllReports
            Write-DrakeLog "Sessao encerrada pelo operador." -Level INFO
            $running = $false
        }
        '0' {
            Write-DrakeLog "Sessao encerrada pelo operador." -Level INFO
            $running = $false
        }
        default {
            Write-Host "  Opcao invalida." -ForegroundColor Red
            Start-Sleep -Seconds 1
        }
    }
}

Write-Host ""
Write-Host "  Ate logo!" -ForegroundColor Cyan
Write-Host "  TXT  : $script:LOG_FILE" -ForegroundColor DarkGray
Write-Host "  JSON : $script:JSON_FILE" -ForegroundColor DarkGray
Write-Host "  HTML : $script:HTML_FILE" -ForegroundColor DarkGray
Write-Host ""
