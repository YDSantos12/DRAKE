function Convert-ToHtmlSafe {
    param([string]$Text)

    if ($null -eq $Text) { return '' }

    return ($Text `
        -replace '&', '&amp;' `
        -replace '<', '&lt;' `
        -replace '>', '&gt;' `
        -replace '"', '&quot;' `
        -replace "'", '&#39;')
}

function Save-JsonReport {
    try {
        $ok   = @($script:ActionResults | Where-Object { $_['success'] }).Count
        $fail = @($script:ActionResults | Where-Object { -not $_['success'] }).Count
        $killActions = @($script:ActionResults | Where-Object { $_['action'] -eq 'kill_session' })
        $killOk      = @($killActions | Where-Object { $_['success'] }).Count
        $killFail    = @($killActions | Where-Object { -not $_['success'] }).Count
        $safeIncidentId = Convert-ToSafeLogText $script:IncidentId
        $safeAnalyst    = Convert-ToSafeLogText $script:Analyst
        $safeReason     = Convert-ToSafeLogText $script:Reason

        @{
            generated_at   = (Get-Date -Format 'o')
            tool           = 'DRAKE'
            version        = $SCRIPT_VER
            incident_id    = $safeIncidentId
            analyst        = $safeAnalyst
            reason         = $safeReason
            executor       = "$env:USERDOMAIN\$env:USERNAME"
            machine        = $env:COMPUTERNAME
            ad_groups      = @($AD_GROUP_SERVIDORES | ForEach-Object { @{ Nome = $_.Nome; Server = $_.Server } })
            total_servers  = @($script:Servidores).Count
            total_actions  = @($script:ActionResults).Count
            success_count  = $ok
            failure_count  = $fail
            total_kill_actions = @($killActions).Count
            kill_success_count = $killOk
            kill_failure_count = $killFail
            dry_run        = $script:DryRun
            aggressive_wmi = $script:AllowProcessTerminateFallback
            log_file       = $script:LOG_FILE
            html_file      = $script:HTML_FILE
            actions        = @($script:ActionResults)
        } | ConvertTo-Json -Depth 10 | Out-File -FilePath $script:JSON_FILE -Encoding UTF8

        Write-DrakeLog "Relatorio JSON salvo: $($script:JSON_FILE)" -Level SUCCESS
        return $script:JSON_FILE
    }
    catch {
        Write-DrakeLog "Falha ao salvar JSON: $($_.Exception.Message)" -Level ERROR
        return $null
    }
}

function Save-HtmlReport {
    try {
        $totalActions = @($script:ActionResults).Count
        $killActions  = @($script:ActionResults | Where-Object { $_['action'] -eq 'kill_session' })
        $safeIncidentId = Convert-ToSafeLogText $script:IncidentId
        $safeAnalyst    = Convert-ToSafeLogText $script:Analyst
        $safeReason     = Convert-ToSafeLogText $script:Reason

        $successCount = @(
            $script:ActionResults |
            Where-Object { $_['success'] }
        ).Count

        $failureCount = @(
            $script:ActionResults |
            Where-Object { -not $_['success'] }
        ).Count

        $distinctUsers = @(
            $script:ActionResults |
            ForEach-Object { $_['user'] } |
            Where-Object { $_ } |
            Sort-Object -Unique
        ).Count

        $distinctHosts = @(
            $script:ActionResults |
            ForEach-Object { $_['server'] } |
            Where-Object { $_ } |
            Sort-Object -Unique
        ).Count

        $methodsUsed = @(
            $script:ActionResults |
            ForEach-Object { $_['method'] } |
            Where-Object { $_ } |
            Sort-Object -Unique
        ) -join ', '

        $killSuccessCount = @(
            $killActions |
            Where-Object { $_['success'] }
        ).Count

        $killFailureCount = @(
            $killActions |
            Where-Object { -not $_['success'] }
        ).Count

        $statusFinal = if ($totalActions -eq 0) {
            'NO ACTION'
        }
        elseif (@($killActions).Count -eq 0) {
            'HUNT ONLY'
        }
        elseif ($killFailureCount -eq 0) {
            'CONTAINED'
        }
        elseif ($killSuccessCount -gt 0) {
            'PARTIAL CONTAINMENT'
        }
        else {
            'CONTAINMENT FAILED'
        }

        $statusClass = switch ($statusFinal) {
            'CONTAINED'           { 'status-success' }
            'PARTIAL CONTAINMENT' { 'status-warn' }
            'CONTAINMENT FAILED'  { 'status-fail' }
            default               { 'status-neutral' }
        }

        $rows = foreach ($r in $script:ActionResults) {
            $rowClass = if ($r['success']) { 'ok' } else { 'fail' }
            $result   = if ($r['success']) { 'SUCCESS' } else { 'FAILED' }

@"
<tr class="$rowClass">
    <td>$(Convert-ToHtmlSafe $r['timestamp'])</td>
    <td>$(Convert-ToHtmlSafe $r['actor'])</td>
    <td>$(Convert-ToHtmlSafe $r['user'])</td>
    <td>$(Convert-ToHtmlSafe $r['server'])</td>
    <td>$(Convert-ToHtmlSafe $r['session_id'])</td>
    <td>$(Convert-ToHtmlSafe $r['session_type'])</td>
    <td>$(Convert-ToHtmlSafe $r['action'])</td>
    <td>$(Convert-ToHtmlSafe $r['method'])</td>
    <td>$result</td>
    <td>$(Convert-ToHtmlSafe $r['detail'])</td>
    <td>$(if ($r['dry_run']) { 'Yes' } else { 'No' })</td>
</tr>
"@
        }

        $dragonHtml = @'
<pre class="dragon">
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
</pre>
'@

        $html = @"
<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="UTF-8">
<title>DRAKE - Incident Response Report</title>
<style>
    body { background: #0b0f14; color: #e5e7eb; font-family: Segoe UI, Arial, sans-serif; margin: 0; padding: 0; }
    .container { max-width: 1600px; margin: 0 auto; padding: 24px; }
    .hero { background: linear-gradient(135deg, #121821 0%, #0f131a 100%); border: 1px solid #243041; border-radius: 16px; padding: 24px; margin-bottom: 20px; box-shadow: 0 0 25px rgba(0,0,0,0.35); }
    .hero-top { display: flex; flex-wrap: wrap; gap: 24px; align-items: flex-start; justify-content: space-between; }
    .brand { flex: 1; min-width: 420px; }
    .logo { font-size: 34px; font-weight: 900; letter-spacing: 2px; color: #ff4d4f; margin-bottom: 8px; }
    .tagline { color: #93a0b3; font-size: 14px; margin-bottom: 10px; }
    .dragon { color: #ff5a5a; background: #0b0f14; border: 1px solid #1f2937; border-radius: 12px; padding: 14px; overflow-x: auto; font-family: Consolas, monospace; font-size: 11px; line-height: 1.05; white-space: pre; box-shadow: inset 0 0 14px rgba(255,77,79,0.08); }
    .badge { display: inline-block; padding: 10px 16px; border-radius: 999px; font-weight: bold; margin-top: 12px; font-size: 13px; }
    .status-success { background: #163a24; color: #8df7a7; }
    .status-warn { background: #4f3b12; color: #ffd166; }
    .status-fail { background: #4a1f1f; color: #ff8b8b; }
    .status-neutral { background: #283241; color: #dce3ed; }
    .meta { min-width: 320px; background: #0b0f14; border: 1px solid #243041; border-radius: 12px; padding: 16px; }
    .meta h3 { margin: 0 0 12px 0; color: #f3f4f6; font-size: 16px; }
    .meta table { width: 100%; border-collapse: collapse; font-size: 13px; }
    .meta td { padding: 8px 6px; border-bottom: 1px solid #1d2530; vertical-align: top; }
    .meta td:first-child { width: 130px; color: #93a0b3; font-weight: 600; }
    .section-title { font-size: 22px; font-weight: 800; margin: 26px 0 14px 0; color: #f8fafc; }
    .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(230px, 1fr)); gap: 16px; margin-bottom: 20px; }
    .card { background: #121821; border: 1px solid #243041; border-radius: 14px; padding: 18px; box-shadow: 0 0 18px rgba(0,0,0,0.18); }
    .card .label { color: #93a0b3; font-size: 12px; text-transform: uppercase; letter-spacing: 0.8px; margin-bottom: 8px; }
    .card .value { color: #ffffff; font-size: 28px; font-weight: 800; }
    .card .small { color: #cbd5e1; font-size: 14px; font-weight: 600; }
    .timeline { background: #121821; border: 1px solid #243041; border-radius: 14px; padding: 18px; margin-bottom: 20px; }
    .timeline ul { margin: 0; padding-left: 18px; }
    .timeline li { margin-bottom: 8px; color: #dbe2ea; }
    table.report { width: 100%; border-collapse: collapse; background: #121821; border: 1px solid #243041; border-radius: 14px; overflow: hidden; box-shadow: 0 0 18px rgba(0,0,0,0.18); }
    table.report th { background: #1a2330; color: #f8fafc; text-align: left; padding: 12px; font-size: 12px; letter-spacing: 0.5px; text-transform: uppercase; position: sticky; top: 0; z-index: 1; }
    table.report td { padding: 11px 12px; border-top: 1px solid #243041; font-size: 13px; vertical-align: top; }
    table.report tr.ok td { background: #0f1f14; }
    table.report tr.fail td { background: #2a1717; }
    table.report tr.warn td { background: #3a2f0a; }
    .footer { margin-top: 24px; color: #93a0b3; font-size: 12px; line-height: 1.6; }
    .mono { font-family: Consolas, monospace; word-break: break-all; }
</style>
</head>
<body>
<div class="container">
    <div class="hero">
        <div class="hero-top">
            <div class="brand">
                <div class="logo">DRAKE</div>
                <div class="tagline">Hunt & Kill Session Tool | CSIRT / Incident Response</div>
                $dragonHtml
                <div class="badge $statusClass">$statusFinal</div>
            </div>

            <div class="meta">
                <h3>Contexto da Execução</h3>
                <table>
                    <tr><td>Ferramenta</td><td>DRAKE v$SCRIPT_VER</td></tr>
                    <tr><td>Incident ID</td><td>$(Convert-ToHtmlSafe $safeIncidentId)</td></tr>
                    <tr><td>Analyst</td><td>$(Convert-ToHtmlSafe $safeAnalyst)</td></tr>
                    <tr><td>Reason</td><td>$(Convert-ToHtmlSafe $safeReason)</td></tr>
                    <tr><td>Executor</td><td>$(Convert-ToHtmlSafe "$env:USERDOMAIN\$env:USERNAME")</td></tr>
                    <tr><td>Origem</td><td>$(Convert-ToHtmlSafe $env:COMPUTERNAME)</td></tr>
                    <tr><td>Grupos AD</td><td>$(Convert-ToHtmlSafe (Get-ConfiguredAdGroupsText))</td></tr>
                    <tr><td>Gerado em</td><td>$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')</td></tr>
                    <tr><td>Dry-Run</td><td>$(if ($script:DryRun) { 'Yes' } else { 'No' })</td></tr>
                    <tr><td>Fallback WMI</td><td>$(if ($script:AllowProcessTerminateFallback) { 'Enabled' } else { 'Disabled' })</td></tr>
                    <tr><td>TXT Log</td><td class="mono">$(Convert-ToHtmlSafe $script:LOG_FILE)</td></tr>
                    <tr><td>JSON</td><td class="mono">$(Convert-ToHtmlSafe $script:JSON_FILE)</td></tr>
                </table>
            </div>
        </div>
    </div>

    <div class="section-title">Resumo Executivo</div>
    <div class="grid">
        <div class="card"><div class="label">Total de Ações</div><div class="value">$totalActions</div></div>
        <div class="card"><div class="label">Sucessos</div><div class="value">$successCount</div></div>
        <div class="card"><div class="label">Falhas</div><div class="value">$failureCount</div></div>
        <div class="card"><div class="label">Kills OK</div><div class="value">$killSuccessCount</div></div>
        <div class="card"><div class="label">Kills Falhos</div><div class="value">$killFailureCount</div></div>
        <div class="card"><div class="label">Usuários Alvo</div><div class="value">$distinctUsers</div></div>
        <div class="card"><div class="label">Servidores Impactados</div><div class="value">$distinctHosts</div></div>
        <div class="card"><div class="label">Métodos Utilizados</div><div class="small">$(Convert-ToHtmlSafe $methodsUsed)</div></div>
    </div>

    <div class="section-title">Atores e Linha de Contexto</div>
    <div class="timeline">
        <ul>
            <li><strong>Analista responsável:</strong> $(Convert-ToHtmlSafe $safeAnalyst)</li>
            <li><strong>Executor técnico:</strong> $(Convert-ToHtmlSafe "$env:USERDOMAIN\$env:USERNAME")</li>
            <li><strong>Incidente:</strong> $(Convert-ToHtmlSafe $safeIncidentId)</li>
            <li><strong>Motivo da ação:</strong> $(Convert-ToHtmlSafe $safeReason)</li>
            <li><strong>Status final:</strong> $statusFinal</li>
        </ul>
    </div>

    <div class="section-title">Ações Detalhadas</div>
    <table class="report">
        <thead>
            <tr>
                <th>Timestamp</th>
                <th>Actor</th>
                <th>User</th>
                <th>Server</th>
                <th>Session ID</th>
                <th>Session Type</th>
                <th>Action</th>
                <th>Method</th>
                <th>Result</th>
                <th>Detail</th>
                <th>Dry-Run</th>
            </tr>
        </thead>
        <tbody>
            $($rows -join "`n")
        </tbody>
    </table>

    <div class="footer">
        Relatório gerado automaticamente por DRAKE - Hunt & Kill Session Tool.<br>
        Este documento foi produzido para fins de resposta a incidentes, rastreabilidade operacional e evidência técnica.
    </div>
</div>
</body>
</html>
"@

        if ($script:PrivGroupResults -and $script:PrivGroupResults.Count -gt 0) {
            $privRows = foreach ($r in $script:PrivGroupResults) {
                $rowClass    = if (-not $r.Enabled) { 'fail' } elseif ($r.AdicionadoRecente) { 'warn' } else { 'ok' }
                $tipoLabel   = if ($r.MembershipType -eq 'Direto') { 'Direto' } else { 'Aninhado' }
                $ativoLabel  = if ($r.Enabled) { 'Sim' } else { 'NÃO' }
                $adicaoLabel = if ($r.AdicionadoRecente) { '[!]' } else { '' }
                $dataLabel   = if ($r.AdicionadoEm) {
                    $r.AdicionadoEm.ToString('yyyy-MM-dd HH:mm')
                } else { 'N/A' }

@"
<tr class="$rowClass">
    <td>$(Convert-ToHtmlSafe $r.Usuario)</td>
    <td>$(Convert-ToHtmlSafe $r.DisplayName)</td>
    <td>$(Convert-ToHtmlSafe $r.GrupoPai)</td>
    <td>$tipoLabel</td>
    <td>$ativoLabel</td>
    <td>$adicaoLabel</td>
    <td>$dataLabel</td>
</tr>
"@
            }

            $recentes = @($script:PrivGroupResults | Where-Object { $_.AdicionadoRecente }).Count
            $desativ  = @($script:PrivGroupResults | Where-Object { -not $_.Enabled }).Count

            $privSection = @"

    <div class="section-title">Grupos Privilegiados — Estado Atual</div>
    <div class="grid">
        <div class="card"><div class="label">Membros Encontrados</div><div class="value">$($script:PrivGroupResults.Count)</div></div>
        <div class="card"><div class="label">Adicionados Recentemente</div><div class="value" style="color:$(if($recentes -gt 0){'#ffd166'}else{'#8df7a7'})">$recentes</div></div>
        <div class="card"><div class="label">Contas Desabilitadas</div><div class="value" style="color:$(if($desativ -gt 0){'#ff8b8b'}else{'#8df7a7'})">$desativ</div></div>
    </div>
    <table class="report">
        <thead>
            <tr>
                <th>Usuário</th>
                <th>Display Name</th>
                <th>Grupo</th>
                <th>Tipo</th>
                <th>Ativo</th>
                <th>Recente</th>
                <th>Adicionado em</th>
            </tr>
        </thead>
        <tbody>
            $($privRows -join "`n")
        </tbody>
    </table>
"@
            $html = $html -replace '(?s)(\s*<div class="footer">)', "$privSection`n`$1"
        }

        $html | Out-File -FilePath $script:HTML_FILE -Encoding UTF8
        Write-DrakeLog "Relatorio HTML salvo: $($script:HTML_FILE)" -Level SUCCESS
        return $script:HTML_FILE
    }
    catch {
        Write-DrakeLog "Falha ao gerar HTML: $($_.Exception.Message)" -Level ERROR
        return $null
    }
}

function Save-AllReports {
    Save-JsonReport | Out-Null
    $html = Save-HtmlReport
    if ($html -and (Test-Path $html)) {
        try { Start-Process $html | Out-Null } catch { Write-DrakeLog "Falha ao abrir HTML automaticamente: $($_.Exception.Message)" -Level DEBUG }
    }
}
