# Config.example.ps1
# copie para src/Config.ps1 e preencha com os dados do seu ambiente
# src/Config.ps1 está no .gitignore — nunca commitar

# AD
$AD_PRIMARY_SERVER   = "corp.example.com"
$AD_SUBDOMAIN_SERVER = "sub.corp.example.com"   # segundo domínio, deixe vazio se não tiver

# grupos AD com os computadores a varrer
$AD_GROUP_SERVIDORES = @(
    @{ Nome = "YOUR_SERVERS_GROUP";   Server = $AD_PRIMARY_SERVER   },
    @{ Nome = "YOUR_SERVERS_GROUP_2"; Server = $AD_SUBDOMAIN_SERVER }
)

$BASE_DIR        = "C:\DRAKE"
$LOG_BASE_DIR    = Join-Path $BASE_DIR "Logs"
$REPORT_BASE_DIR = Join-Path $BASE_DIR "Reports"

$SCRIPT_VER    = "1.1"
$TIMESTAMP_RUN = Get-Date -Format "yyyyMMdd_HHmmss"

# paralelismo — ajuste conforme o tamanho do ambiente
$MAX_PARALLEL_PRECHECK = 120
$MAX_PARALLEL_QUSER    = 20
$MAX_PARALLEL_WMI      = 8

# timeouts em ms (WMI_HARD_TIMEOUT_SEC é em segundos)
$TIMEOUT_MS          = 20000
$TIMEOUT_WMI_MS      = 10000
$QUSER_TIMEOUT_MS    = 8000
$TCP_PRECHECK_MS     = 1000
$WMI_HARD_TIMEOUT_SEC = 20

$POST_KILL_CONFIRM_RETRIES            = 3
$POST_KILL_CONFIRM_INITIAL_DELAY_MS   = 500
$POST_KILL_CONFIRM_BACKOFF_MS         = 500

$CACHE_STALE_WARNING_MINUTES = 10

# 2=console 3=rede 10=rdp 12=rdp-cache (4=batch e 5=service excluídos)
$LOGON_TIPOS = @(2, 3, 10, 12)

# false por padrão — só habilitar se rwinsta/logoff não derem conta
$ALLOW_PROCESS_TERMINATE_FALLBACK_DEFAULT = $false


$script:LOG_FILE      = $null
$script:JSON_FILE     = $null
$script:HTML_FILE     = $null
$script:ActionResults = [System.Collections.Generic.List[hashtable]]::new()
$script:DryRun        = $false
$script:Servidores    = @()
$script:UltimaVarredura = @()
$script:UltimaVarreduraAt = $null
$script:UltimoUsuario = ''
$script:AllowProcessTerminateFallback = $ALLOW_PROCESS_TERMINATE_FALLBACK_DEFAULT

$script:IncidentId = ''
$script:Analyst    = ''
$script:Reason     = ''

# grupos privilegiados — não alterar built-in, adicionar custom abaixo
$script:PRIV_GROUPS_BUILTIN = @(
    'Domain Admins',
    'Enterprise Admins',
    'Schema Admins',
    'Administrators',
    'Backup Operators',
    'Account Operators',
    'Server Operators',
    'Group Policy Creator Owners',
    'Protected Users'
)

# adicione grupos específicos do seu ambiente aqui
$script:PRIV_GROUPS_CUSTOM = @(
    # 'Infra_Admins',
    # 'DB_Admins'
)

# janela de detecção recente (h) e lookback total (h * multiplier)
$script:PRIV_GROUPS_RECENT_HOURS = 24
$script:PRIV_GROUPS_LOOKBACK_MULTIPLIER = 7

$script:PrivGroupResults = [System.Collections.Generic.List[pscustomobject]]::new()
