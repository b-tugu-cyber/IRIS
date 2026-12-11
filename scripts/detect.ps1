# Auto-detects the IRIS server from this PC's VS Code settings (no password is read here).
#   Server     : VS Code user settings "intersystems.servers" (the "/default" entry, or the only one,
#                or the one a VS Code workspace connects to)
#   Namespace  : "objectscript.conn.ns" of a recently opened VS Code workspace that uses that server
# Windows PowerShell 5.1 and PowerShell 7 compatible.

# Removes // and /* */ comments and trailing commas (VS Code settings are JSONC), keeping string contents intact.
function ConvertFrom-Jsonc {
    param([string]$Text)
    $sb = New-Object Text.StringBuilder
    $i = 0; $n = $Text.Length; $inStr = $false
    while ($i -lt $n) {
        $c = $Text[$i]
        if ($inStr) {
            [void]$sb.Append($c)
            if ($c -eq '\' -and ($i + 1) -lt $n) { [void]$sb.Append($Text[$i + 1]); $i += 2; continue }
            if ($c -eq '"') { $inStr = $false }
            $i++; continue
        }
        if ($c -eq '"') { $inStr = $true; [void]$sb.Append($c); $i++; continue }
        if ($c -eq '/' -and ($i + 1) -lt $n -and $Text[$i + 1] -eq '/') {
            while ($i -lt $n -and $Text[$i] -ne "`n") { $i++ }
            continue
        }
        if ($c -eq '/' -and ($i + 1) -lt $n -and $Text[$i + 1] -eq '*') {
            $i += 2
            while (($i + 1) -lt $n -and -not ($Text[$i] -eq '*' -and $Text[$i + 1] -eq '/')) { $i++ }
            $i += 2; continue
        }
        [void]$sb.Append($c); $i++
    }
    $clean = [regex]::Replace($sb.ToString(), ',(\s*[}\]])', '$1')
    return ($clean | ConvertFrom-Json)
}

function Get-JsonProp {
    param($Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    $p = $Obj.PSObject.Properties[$Name]
    if ($p) { return $p.Value }
    return $null
}

# Returns @{ Name; Scheme; Host; Port; Username; Namespace; Source } or $null
function Find-IrisServer {
    $userSettings = Join-Path $env:APPDATA 'Code\User\settings.json'
    if (-not (Test-Path $userSettings)) { return $null }
    $vs = ConvertFrom-Jsonc (Get-Content -Raw -Encoding UTF8 $userSettings)
    $servers = Get-JsonProp $vs 'intersystems.servers'
    if (-not $servers) { return $null }
    $names = @($servers.PSObject.Properties | Where-Object { $_.Name -ne '/default' -and $_.Value -is [pscustomobject] } | ForEach-Object { $_.Name })
    if ($names.Count -eq 0) { return $null }

    # workspaces opened in VS Code: their objectscript.conn tells which server and namespace they use
    $conns = @()
    $wsRoot = Join-Path $env:APPDATA 'Code\User\workspaceStorage'
    if (Test-Path $wsRoot) {
        foreach ($wj in (Get-ChildItem $wsRoot -Directory | Sort-Object LastWriteTime -Descending | Select-Object -First 50)) {
            $f = Join-Path $wj.FullName 'workspace.json'
            if (-not (Test-Path $f)) { continue }
            try { $uri = Get-JsonProp (Get-Content -Raw $f | ConvertFrom-Json) 'folder' } catch { continue }
            if (-not $uri -or -not $uri.StartsWith('file:///')) { continue }
            $path = [Uri]::UnescapeDataString($uri.Substring(8)).Replace('/', '\')
            $ws = Join-Path $path '.vscode\settings.json'
            if (-not (Test-Path $ws)) { continue }
            try { $conn = Get-JsonProp (ConvertFrom-Jsonc (Get-Content -Raw -Encoding UTF8 $ws)) 'objectscript.conn' } catch { continue }
            $srv = Get-JsonProp $conn 'server'
            if ($srv) { $conns += [pscustomobject]@{ Server = $srv; Ns = (Get-JsonProp $conn 'ns'); Folder = $path } }
        }
    }

    $name = Get-JsonProp $servers '/default'
    if (-not $name -or ($names -notcontains $name)) {
        if ($names.Count -eq 1) { $name = $names[0] }
        else {
            $used = @($conns | Where-Object { $names -contains $_.Server } | Select-Object -ExpandProperty Server -Unique)
            if ($used.Count -ge 1) { $name = $used[0] } else { return $null }
        }
    }
    $entry = Get-JsonProp $servers $name
    $web = Get-JsonProp $entry 'webServer'
    $ns = ($conns | Where-Object { $_.Server -eq $name -and $_.Ns } | Select-Object -First 1)
    $scheme = Get-JsonProp $web 'scheme'; if (-not $scheme) { $scheme = 'http' }
    $hostName = Get-JsonProp $web 'host'; if (-not $hostName) { $hostName = 'localhost' }
    $port = Get-JsonProp $web 'port'; if (-not $port) { $port = 52773 }
    $user = Get-JsonProp $entry 'username'; if (-not $user) { $user = '_SYSTEM' }
    $nsName = 'USER'; $src = 'default'
    if ($ns) { $nsName = $ns.Ns; $src = $ns.Folder }
    return @{ Name = $name; Scheme = $scheme; Host = $hostName; Port = [int]$port; Username = $user; Namespace = $nsName; NamespaceSource = $src; ServerCount = $names.Count }
}
