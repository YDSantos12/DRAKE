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
            'CONTAINED'           { 's-ok' }
            'PARTIAL CONTAINMENT' { 's-warn' }
            'CONTAINMENT FAILED'  { 's-fail' }
            default               { 's-none' }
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

        $html = @"
<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="UTF-8">
<title>DRAKE — $safeIncidentId</title>
<style>
* { box-sizing: border-box; margin: 0; padding: 0; }
body {
    background: #0d0d0d;
    color: #c0c0c0;
    font-family: Consolas, 'Courier New', monospace;
    font-size: 13px;
    padding: 24px;
}
.wrap { max-width: 1400px; margin: 0 auto; }

.hdr {
    border: 1px solid #2a2a2a;
    background: #111;
    padding: 16px 20px;
    margin-bottom: 16px;
}
.hdr-title {
    color: #39ff14;
    font-size: 15px;
    font-weight: bold;
    letter-spacing: 1px;
    margin-bottom: 14px;
}
.status {
    display: inline-block;
    padding: 1px 8px;
    font-size: 11px;
    font-weight: bold;
    letter-spacing: 1px;
    margin-left: 10px;
    vertical-align: middle;
}
.s-ok   { background: #0a1f0a; color: #39ff14; border: 1px solid #1a4a1a; }
.s-warn { background: #1f1800; color: #ffcc00; border: 1px solid #4a3c00; }
.s-fail { background: #1f0808; color: #ff4444; border: 1px solid #4a1818; }
.s-none { background: #1a1a1a; color: #666;    border: 1px solid #333; }

.kv { display: grid; grid-template-columns: 160px 1fr; row-gap: 3px; }
.kv .k { color: #555; }
.kv .v { color: #c0c0c0; }
.kv .vm { color: #888; word-break: break-all; }

.summary {
    border: 1px solid #2a2a2a;
    background: #111;
    padding: 10px 20px;
    margin-bottom: 16px;
    color: #666;
}
.summary span { margin-right: 28px; }
.summary .n  { color: #c0c0c0; }
.summary .ok { color: #39ff14; }
.summary .fl { color: #ff4444; }

.sec {
    color: #39ff14;
    font-size: 11px;
    letter-spacing: 2px;
    text-transform: uppercase;
    border-bottom: 1px solid #222;
    padding-bottom: 5px;
    margin: 18px 0 8px 0;
}

table.t { width: 100%; border-collapse: collapse; }
table.t th {
    background: #111;
    color: #555;
    text-align: left;
    padding: 5px 10px;
    font-size: 11px;
    letter-spacing: 0.5px;
    text-transform: uppercase;
    border-bottom: 1px solid #2a2a2a;
    white-space: nowrap;
}
table.t td {
    padding: 4px 10px;
    border-bottom: 1px solid #161616;
    color: #a0a0a0;
    font-size: 12px;
    vertical-align: top;
}
table.t tr.ok   td { background: #0a130a; }
table.t tr.fail td { background: #160808; }
table.t tr.warn td { background: #141000; }
table.t tr:hover td { background: #1a1a1a; }

.ftr {
    margin-top: 20px;
    color: #2a2a2a;
    font-size: 11px;
    border-top: 1px solid #1a1a1a;
    padding-top: 8px;
}
.mono { font-family: Consolas, 'Courier New', monospace; word-break: break-all; }
</style>
</head>
<body>
<div class="wrap">

    <div class="hdr">
        <div class="hdr-title">DRAKE v$SCRIPT_VER
            <span class="status $statusClass">$statusFinal</span>
        </div>
        <div class="kv">
            <span class="k">incident_id</span><span class="v">$(Convert-ToHtmlSafe $safeIncidentId)</span>
            <span class="k">analyst</span><span class="v">$(Convert-ToHtmlSafe $safeAnalyst)</span>
            <span class="k">executor</span><span class="v">$(Convert-ToHtmlSafe "$env:USERDOMAIN\$env:USERNAME") @ $(Convert-ToHtmlSafe $env:COMPUTERNAME)</span>
            <span class="k">reason</span><span class="v">$(Convert-ToHtmlSafe $safeReason)</span>
            <span class="k">generated</span><span class="v">$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')</span>
            <span class="k">dry_run</span><span class="v">$(if ($script:DryRun) { 'Yes' } else { 'No' })</span>
            <span class="k">wmi_fallback</span><span class="v">$(if ($script:AllowProcessTerminateFallback) { 'Enabled' } else { 'Disabled' })</span>
            <span class="k">ad_groups</span><span class="v">$(Convert-ToHtmlSafe (Get-ConfiguredAdGroupsText))</span>
            <span class="k">servers_loaded</span><span class="v">$(@($script:Servidores).Count)</span>
            <span class="k">log</span><span class="vm mono">$(Convert-ToHtmlSafe $script:LOG_FILE)</span>
            <span class="k">json</span><span class="vm mono">$(Convert-ToHtmlSafe $script:JSON_FILE)</span>
        </div>
    </div>

    <div class="summary">
        <span>actions <span class="n">$totalActions</span></span>
        <span>success <span class="ok">$successCount</span></span>
        <span>failed <span class="fl">$failureCount</span></span>
        <span>kills <span class="n">$(@($killActions).Count)</span></span>
        <span>kill_ok <span class="ok">$killSuccessCount</span></span>
        <span>kill_fail <span class="fl">$killFailureCount</span></span>
        <span>targets <span class="n">$distinctUsers</span></span>
        <span>hosts <span class="n">$distinctHosts</span></span>
        <span>methods <span class="n">$(Convert-ToHtmlSafe $methodsUsed)</span></span>
    </div>

    <div class="sec">actions</div>
    <table class="t">
        <thead>
            <tr>
                <th>timestamp</th>
                <th>actor</th>
                <th>user</th>
                <th>server</th>
                <th>sid</th>
                <th>type</th>
                <th>action</th>
                <th>method</th>
                <th>result</th>
                <th>detail</th>
                <th>dry</th>
            </tr>
        </thead>
        <tbody>
            $($rows -join "`n")
        </tbody>
    </table>

    <div class="ftr">DRAKE v$SCRIPT_VER — $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')</div>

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

    <div class="sec">privileged groups</div>
    <div class="summary">
        <span>members <span class="n">$($script:PrivGroupResults.Count)</span></span>
        <span>added_recently <span class="$(if($recentes -gt 0){'fl'}else{'ok'})">$recentes</span></span>
        <span>disabled_accounts <span class="$(if($desativ -gt 0){'fl'}else{'ok'})">$desativ</span></span>
    </div>
    <table class="t">
        <thead>
            <tr>
                <th>user</th>
                <th>display name</th>
                <th>group</th>
                <th>type</th>
                <th>enabled</th>
                <th>recent</th>
                <th>added</th>
            </tr>
        </thead>
        <tbody>
            $($privRows -join "`n")
        </tbody>
    </table>
"@
            $html = $html -replace '(?s)(\s*<div class="ftr">)', "$privSection`n`$1"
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
