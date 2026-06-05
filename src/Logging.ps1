function Write-DrakeLog {
    param(
        [string]$Message,
        [ValidateSet('INFO','WARN','ERROR','SUCCESS','DEBUG')]
        [string]$Level = 'INFO'
    )

    $ts = Get-Date -Format 'yyyy-MM-ddTHH:mm:ss'
    $line = "$ts [$($Level.PadRight(7))] $Message"

    $color = switch ($Level) {
        'INFO'    { 'White' }
        'WARN'    { 'Yellow' }
        'ERROR'   { 'Red' }
        'SUCCESS' { 'Green' }
        'DEBUG'   { 'Gray' }
    }

    Write-Host "  $line" -ForegroundColor $color
    $line | Out-File -FilePath $script:LOG_FILE -Encoding UTF8 -Append
}

function Register-Action {
    param(
        [string]$Server,
        [string]$User,
        [string]$Method,
        [bool]$Success,
        [string]$Detail = '',
        [string]$Action = '',
        [string]$SessionId = '',
        [string]$SessionType = '',
        [string]$Actor = ''
    )

    $status = if ($Success) { 'SUCCESS' } else { 'FAILED' }

    $msg = "[$status] Server=$Server User=$User Method=$Method"
    if ($Action)    { $msg += " Action=$Action" }
    if ($SessionId) { $msg += " SessionId=$SessionId" }
    if ($Detail)    { $msg += " Detail=$Detail" }

    Write-DrakeLog $msg -Level $(if ($Success) { 'SUCCESS' } else { 'WARN' })

    $script:ActionResults.Add(@{
        timestamp    = (Get-Date -Format 'o')
        server       = $Server
        user         = $User
        method       = $Method
        success      = $Success
        detail       = $Detail
        action       = $Action
        session_id   = $SessionId
        session_type = $SessionType
        actor        = $(if ($Actor) { $Actor } else { "$env:USERDOMAIN\$env:USERNAME" })
        dry_run      = $script:DryRun
    })
}

function Write-Section {
    param([string]$Title)
    Write-Host ""
    Write-Host "  -- $Title --" -ForegroundColor Cyan
    Write-Host ""
}

function Pause-Menu {
    Write-Host ""
    Write-Host "  Pressione Enter para voltar ao menu..." -ForegroundColor DarkGray
    Read-Host | Out-Null
}
