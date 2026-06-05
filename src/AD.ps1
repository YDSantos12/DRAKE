function Load-ServersFromAD {
    Write-Section "CARREGANDO SERVIDORES DOS GRUPOS AD"
    Write-DrakeLog "Consultando grupos AD configurados..." -Level INFO

    if (-not (Ensure-ADModule)) { return $false }

    try {
        $todosServidores = New-Object System.Collections.Generic.List[string]

        foreach ($grupoInfo in $AD_GROUP_SERVIDORES) {
            $grupo  = $grupoInfo.Nome
            $server = $grupoInfo.Server

            try {
                Write-DrakeLog "Consultando grupo '$grupo' no contexto '$server'" -Level INFO

                $membros = Get-ADGroupMember -Identity $grupo -Server $server -Recursive -ErrorAction Stop |
                    Where-Object { $_.objectClass -eq 'computer' } |
                    Select-Object -ExpandProperty Name

                foreach ($srv in $membros) {
                    if ($srv -and -not $todosServidores.Contains($srv)) {
                        $todosServidores.Add($srv)
                    }
                }

                Write-DrakeLog "Grupo '$grupo' carregado com sucesso. Hosts encontrados: $(@($membros).Count)" -Level SUCCESS
            }
            catch {
                Write-DrakeLog "Falha ao consultar grupo '$grupo' no contexto '$server': $($_.Exception.Message)" -Level WARN
            }
        }

        $listaFinal = $todosServidores | Sort-Object -Unique

        if (-not $listaFinal -or @($listaFinal).Count -eq 0) {
            Write-DrakeLog "Nenhum computador encontrado nos grupos configurados." -Level WARN
            return $false
        }

        $script:Servidores = @($listaFinal)

        Write-Host ""
        Write-Host "  Resumo de carga por grupo:" -ForegroundColor Cyan
        foreach ($grupoInfo in $AD_GROUP_SERVIDORES) {
            Write-Host "   - $($grupoInfo.Nome) @ $($grupoInfo.Server)" -ForegroundColor DarkGray
        }
        Write-Host "  Total final consolidado: $($script:Servidores.Count)" -ForegroundColor Green
        Write-Host ""

        Write-DrakeLog "Total final de servidores carregados: $($script:Servidores.Count)" -Level SUCCESS
        return $true
    }
    catch {
        Write-DrakeLog "Erro geral ao consultar grupos AD: $($_.Exception.Message)" -Level ERROR
        return $false
    }
}

function Load-ServersFromFile {
    param([string]$FilePath)

    if (-not (Test-Path -LiteralPath $FilePath)) {
        Write-DrakeLog "Arquivo nao encontrado: $FilePath" -Level ERROR
        return $false
    }

    $lista = Get-Content -LiteralPath $FilePath -Encoding UTF8 |
        Where-Object { $_.Trim() -ne '' -and -not $_.TrimStart().StartsWith('#') } |
        ForEach-Object { $_.Trim() } |
        Sort-Object -Unique

    if (@($lista).Count -eq 0) {
        Write-DrakeLog "Arquivo vazio ou sem entradas validas." -Level WARN
        return $false
    }

    $script:Servidores = @($lista)
    Write-DrakeLog "Carregados $($script:Servidores.Count) servidores de '$FilePath'" -Level SUCCESS
    return $true
}
