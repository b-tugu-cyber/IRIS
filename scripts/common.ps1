# Shared helpers for the iris-agentic-dev kit (Windows PowerShell 5.1 and PowerShell 7 compatible)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# Copies one file. Some endpoint-security products make Copy-Item / CopyFile fail with
# "The parameter is incorrect"; then fall back to reading and writing the bytes (no streams, no metadata).
function Copy-FileSafe {
    param([string]$Source, [string]$Destination)
    try { Copy-Item -LiteralPath $Source -Destination $Destination -Force -ErrorAction Stop }
    catch {
        $dir = Split-Path -Parent $Destination
        if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        [IO.File]::WriteAllBytes($Destination, [IO.File]::ReadAllBytes($Source))
    }
}

# Copies a folder tree file by file with Copy-FileSafe
function Copy-DirSafe {
    param([string]$Source, [string]$Destination)
    $root = (Resolve-Path -LiteralPath $Source).Path.TrimEnd('\')
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    Get-ChildItem -LiteralPath $root -Recurse -File | ForEach-Object {
        Copy-FileSafe -Source $_.FullName -Destination (Join-Path $Destination $_.FullName.Substring($root.Length + 1))
    }
}

. (Join-Path $PSScriptRoot 'json.ps1')
$KitRoot     = Split-Path -Parent $PSScriptRoot
$ConfigDir   = Join-Path $KitRoot 'config'
$LogDir      = Join-Path $KitRoot 'logs'
$SettingsFile = Join-Path $ConfigDir 'settings.json'
if (-not (Test-Path $SettingsFile)) {
    # First run: build the local settings from the example, filling the server from VS Code Server Manager.
    . (Join-Path $PSScriptRoot 'detect.ps1')
    $example = Get-Content -Raw -Encoding UTF8 (Join-Path $ConfigDir 'settings.example.json') | ConvertFrom-Json
    $found = $null
    try { $found = Find-IrisServer } catch { Write-Host ("Auto-detect failed: " + $_.Exception.Message) -ForegroundColor Yellow }
    if ($found) {
        foreach ($k in 'Name', 'Scheme', 'Host', 'Port', 'Namespace', 'Username') { $example.Server.$k = $found[$k] }
        $example.ClaudeProjectPath = ''
        [IO.File]::WriteAllText($SettingsFile, ($example | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false)))
        Write-Host ''
        Write-Host ("Auto-detected from VS Code: server '{0}' {1}://{2}:{3} user {4}, namespace {5} (from {6})" -f `
            $found.Name, $found.Scheme, $found.Host, $found.Port, $found.Username, $found.Namespace, $found.NamespaceSource) -ForegroundColor Cyan
        Write-Host "Saved to $SettingsFile (edit it and run setup again if anything is wrong)." -ForegroundColor Cyan
        Write-Host ''
    } else {
        Copy-FileSafe (Join-Path $ConfigDir 'settings.example.json') $SettingsFile
        Write-Host ''
        Write-Host 'Could not find an IRIS server in VS Code Server Manager (intersystems.servers).' -ForegroundColor Yellow
        Write-Host "Created $SettingsFile from the example: edit Server (Name/Host/Port/Namespace/Username), then run setup again." -ForegroundColor Yellow
        Write-Host ''
        exit 2
    }
}
$Settings    = Get-Content -Raw -Encoding UTF8 $SettingsFile | ConvertFrom-Json
$ExePath     = Join-Path $KitRoot $Settings.AssetName
$ServerName  = $Settings.Server.Name

if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir | Out-Null }
$LogFile = Join-Path $LogDir ('iad-' + (Get-Date -Format 'yyyyMM') + '.log')

# GitHub requires TLS 1.2 (Windows PowerShell 5.1 may default to older protocols)
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Add-Content -Path $LogFile -Value $line -Encoding UTF8
    $color = 'Gray'
    if ($Level -eq 'OK')   { $color = 'Green' }
    if ($Level -eq 'WARN') { $color = 'Yellow' }
    if ($Level -eq 'ERROR'){ $color = 'Red' }
    Write-Host $line -ForegroundColor $color
}

# Runs the iad binary and returns its stdout lines (stderr is discarded: it carries log noise)
function Invoke-Iad {
    param([string]$Exe = $ExePath, [string[]]$Arguments)
    $out = & $Exe @Arguments 2>$null
    return $out
}

# Is the installed exe intact? (runs, and matches SHA256SUMS when that file is present)
# Returns '' when OK, otherwise the reason.
function Test-IadBinary {
    if (-not (Test-Path $ExePath)) { return 'missing' }
    if (-not (Get-IadVersion)) { return 'does not run' }
    $sumFile = Join-Path $KitRoot 'SHA256SUMS'
    if (Test-Path $sumFile) {
        $expected = $null
        foreach ($line in Get-Content $sumFile) {
            $parts = $line -split '\s+', 2
            if ($parts.Count -eq 2 -and $parts[1].TrimStart('*').Trim() -eq $Settings.AssetName) { $expected = $parts[0].ToLower() }
        }
        if ($expected -and ((Get-FileHash -Algorithm SHA256 -Path $ExePath).Hash.ToLower() -ne $expected)) { return 'SHA256 mismatch (modified or corrupted)' }
    }
    return ''
}

# Runs $Action up to $Tries times, waiting between tries (for files held by antivirus scanners).
function Invoke-WithRetry {
    param([scriptblock]$Action, [string]$What = 'operation', [int]$Tries = 6, [int]$WaitSeconds = 5)
    for ($t = 1; $t -le $Tries; $t++) {
        try { & $Action; return }
        catch {
            if ($t -eq $Tries) { throw ("Could not {0} after {1} tries: {2}. If antivirus blocks it, allow the kit folder or try again in a minute." -f $What, $Tries, $_.Exception.Message) }
            Write-Log ("Could not {0} (try {1}/{2}): {3} - retrying in {4}s" -f $What, $t, $Tries, $_.Exception.Message, $WaitSeconds) 'WARN'
            Start-Sleep -Seconds $WaitSeconds
        }
    }
}

function Get-IadVersion {
    param([string]$Exe = $ExePath)
    if (-not (Test-Path $Exe)) { return $null }
    $v = (Invoke-Iad -Exe $Exe -Arguments @('--version')) | Select-Object -First 1
    if ($v -match '(\d+\.\d+\.\d+)') { return [version]$Matches[1] }
    return $null
}

# Reads the last JSON line an iad tool call printed
function Get-LastJson {
    param([object[]]$Lines)
    for ($i = $Lines.Count - 1; $i -ge 0; $i--) {
        $l = [string]$Lines[$i]
        if ($l.TrimStart().StartsWith('{')) {
            try { return ($l | ConvertFrom-Json) } catch {}
        }
    }
    return $null
}

# Adds "<ServerKey>": <EntryJson> into ~/.claude.json WITHOUT re-serialising the file
# (a ConvertFrom-Json/ConvertTo-Json round trip changes other settings, e.g. arrays and dates).
# ProjectKey empty  -> top-level "mcpServers" (all projects)
# ProjectKey given  -> projects[ProjectKey].mcpServers (the project must already exist in the file)
function Add-ClaudeMcpServer {
    param([string]$Path, [string]$ServerKey, [string]$EntryJson, [string]$ProjectKey = '')
    $text = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)

    # Finds the character index just after the opening '{' of the object value of "$Key".
    # Depth is counted from $Start: 1 when $Start is before the root '{', 0 when $Start is just inside an object.
    # Returns -1 if not found before that object closes.
    function Find-ObjectValue([string]$t, [string]$Key, [int]$Depth, [int]$Start) {
        $d = 0; $i = $Start; $n = $t.Length
        $target = '"' + $Key + '"'
        while ($i -lt $n) {
            $c = $t[$i]
            if ($c -eq '"') {
                # read the whole string
                $j = $i + 1
                while ($j -lt $n) { if ($t[$j] -eq '\') { $j += 2; continue }; if ($t[$j] -eq '"') { break }; $j++ }
                $str = $t.Substring($i, $j - $i + 1)
                if ($d -eq $Depth -and $str -eq $target) {
                    $k = $j + 1
                    while ($k -lt $n -and [char]::IsWhiteSpace($t[$k])) { $k++ }
                    if ($k -lt $n -and $t[$k] -eq ':') {
                        $k++
                        while ($k -lt $n -and [char]::IsWhiteSpace($t[$k])) { $k++ }
                        if ($k -lt $n -and $t[$k] -eq '{') { return ($k + 1) }
                    }
                }
                $i = $j + 1; continue
            }
            if ($c -eq '{' -or $c -eq '[') { $d++ }
            elseif ($c -eq '}' -or $c -eq ']') { $d--; if ($d -lt 0) { return -1 } }
            $i++
        }
        return -1
    }

    # where to insert: top level (depth 1 inside the root object) or inside projects[ProjectKey]
    $scopeStart = 0; $depth = 1
    if ($ProjectKey) {
        $p = Find-ObjectValue $text 'projects' 1 0
        if ($p -lt 0) { throw 'No "projects" section in ~/.claude.json: open the project in Claude Code once, then run setup again.' }
        $q = Find-ObjectValue $text $ProjectKey 0 $p
        if ($q -lt 0) { throw "Project '$ProjectKey' is not in ~/.claude.json: open it in Claude Code once, then run setup again." }
        $scopeStart = $q; $depth = 0
    }
    $m = Find-ObjectValue $text 'mcpServers' $depth $scopeStart
    $item = '"' + $ServerKey + '": ' + $EntryJson
    if ($m -ge 0) {
        $rest = $text.Substring($m).TrimStart()
        $sep = ','; if ($rest.StartsWith('}')) { $sep = '' }
        $new = $text.Substring(0, $m) + $item + $sep + $text.Substring($m)
    } else {
        $insertAt = $scopeStart
        if (-not $ProjectKey) { $insertAt = $text.IndexOf('{') + 1 }
        $rest = $text.Substring($insertAt).TrimStart()
        $sep = ','; if ($rest.StartsWith('}')) { $sep = '' }
        $new = $text.Substring(0, $insertAt) + '"mcpServers": {' + $item + '}' + $sep + $text.Substring($insertAt)
    }
    Assert-ValidJson $new   # must still be valid JSON, or nothing is written
    [IO.File]::WriteAllText($Path, $new, (New-Object Text.UTF8Encoding($false)))
}

# Claude Code's global config file: $CLAUDE_CONFIG_DIR\.claude.json when that variable is set, else ~/.claude.json
function Get-ClaudeJsonPath {
    if ($env:CLAUDE_CONFIG_DIR) { return (Join-Path $env:CLAUDE_CONFIG_DIR '.claude.json') }
    return (Join-Path $HOME '.claude.json')
}

# Normalised form of a Windows path for comparison (slashes, case)
function ConvertTo-PathKey { param([string]$P) if (-not $P) { return '' } return $P.Replace('/', '\').TrimEnd('\').ToLowerInvariant() }

# Returns the "command" of every iris-agentic-dev MCP entry in ~/.claude.json (top level and per project).
function Get-ClaudeMcpCommands {
    param([string]$Path)
    $cmds = @()
    if (-not (Test-Path $Path)) { return $cmds }
    # read only, case-sensitive (the file can hold project keys that differ only in case)
    return @(Get-IadMcpCommandsFromText ([IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)))
}

# Points every iris-agentic-dev MCP entry at $NewExe (after the kit folder was moved).
# Edits only the "command" strings as text; the rest of the file is untouched. Returns the number of entries fixed.
function Repair-ClaudeMcpPath {
    param([string]$Path, [string]$NewExe)
    $newKey = ConvertTo-PathKey $NewExe
    $stale = @(Get-ClaudeMcpCommands -Path $Path | Where-Object { (ConvertTo-PathKey $_) -ne $newKey } | Select-Object -Unique)
    if ($stale.Count -eq 0) { return 0 }
    $text = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    $newJson = $NewExe.Replace('\', '/')
    $fixed = 0
    foreach ($old in $stale) {
        # the path may be stored with forward slashes or with escaped backslashes
        foreach ($form in @($old, $old.Replace('\', '\\'), $old.Replace('\', '/'))) {
            $pattern = '("command"\s*:\s*")' + [regex]::Escape($form) + '"'
            $count = [regex]::Matches($text, $pattern).Count
            if ($count -gt 0) {
                $text = [regex]::Replace($text, $pattern, { param($m) $m.Groups[1].Value + $newJson + '"' })
                $fixed += $count
            }
        }
    }
    if ($fixed -gt 0) {
        Assert-ValidJson $text   # must still be valid JSON, or nothing is written
        [IO.File]::WriteAllText($Path, $text, (New-Object Text.UTF8Encoding($false)))
    }
    return $fixed
}

$AutoUpdateTaskName = 'iris-agentic-dev auto-update'

# Path of update.ps1 the auto-update task runs, or $null if there is no task
function Get-AutoUpdateTaskScript {
    $t = $null
    try { $t = Get-ScheduledTask -TaskName $AutoUpdateTaskName -ErrorAction Stop } catch { return $null }
    $a = [string]($t.Actions | Select-Object -First 1).Arguments
    if ($a -match '-File\s+"([^"]+)"') { return $Matches[1] }
    return ''
}

# Claude Code reads personal skills from ~/.claude/skills/<name>/SKILL.md.
# iad 1.7.x writes its "claude-code" copies to %APPDATA%\Claude\skills instead (not read by Claude Code),
# so the kit lets iad write there and then moves each skill into ~/.claude/skills.
$ClaudeSkillDir = Join-Path $HOME '.claude\skills'

function Test-SkillInstalled {
    param([string]$Name)
    return (Test-Path (Join-Path $ClaudeSkillDir ($Name + '\SKILL.md')))
}

# Installs (or refreshes) the given skills into ~/.claude/skills. Returns the names that failed.
function Install-Skills {
    param([string[]]$Names)
    $failed = @()
    if (-not $Names -or $Names.Count -eq 0) { return $failed }
    $null = Invoke-Iad -Arguments (@('skill', 'install') + $Names + @('--agent', 'claude-code'))
    $iadDir = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Claude\skills'
    if (-not (Test-Path $ClaudeSkillDir)) { New-Item -ItemType Directory -Force -Path $ClaudeSkillDir | Out-Null }
    foreach ($n in $Names) {
        $src = Join-Path $iadDir $n
        $dst = Join-Path $ClaudeSkillDir $n
        if (-not (Test-Path (Join-Path $src 'SKILL.md'))) { $failed += $n; continue }
        if (Test-Path -LiteralPath $dst) {
            $dstSkill = Join-Path $dst 'SKILL.md'
            if (Test-Path -LiteralPath $dstSkill) {
                # never overwrite a skill of the same name that iad did not write
                $mine = ([IO.File]::ReadAllText($dstSkill)).Contains('managed_by: "iris-agentic-dev"')
                if (-not $mine) { Write-Log "Skill $n : $dst exists and is not managed by iad; left as is." 'WARN'; continue }
            }
            # an iad copy, or a folder left half-copied by an earlier failed run: replace it
            Remove-Item -LiteralPath $dst -Recurse -Force
        }
        Copy-DirSafe -Source $src -Destination $dst
        Remove-Item -Recurse -Force $src -ErrorAction SilentlyContinue
        if (-not (Test-SkillInstalled $n)) { $failed += $n }
    }
    # leave no empty folder behind in the desktop app's data directory
    if ((Test-Path $iadDir) -and -not (Get-ChildItem $iadDir -Force)) { Remove-Item $iadDir -Force -ErrorAction SilentlyContinue }
    return $failed
}

# Runs the iad binary with an argument string and returns stdout + stderr as text
# (native stderr must not become a terminating error under $ErrorActionPreference = 'Stop').
function Invoke-IadText {
    param([string]$ArgumentString, [string]$Exe = $ExePath)
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe; $psi.Arguments = $ArgumentString
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEnd(); $e = $p.StandardError.ReadToEnd(); $p.WaitForExit()
    return ($o + "`n" + $e)
}

# Judges the user IRIS reported for the login check.
# Returns @{ Level = 'OK' | 'NG' | 'WARN'; Message = ... }
function Get-LoginAssessment {
    param([string]$User, [string]$Expected = $Settings.Server.Username)
    if (-not $User) {
        $why = ''; if (Get-Variable -Name IadLastError -Scope Script -ErrorAction SilentlyContinue) { $why = $script:IadLastError }
        if ($why.Length -gt 140) { $why = $why.Substring(0, 140) + '...' }
        return @{ Level = 'NG'; Message = ('FAILED ({0}) -> {1}' -f $(if ($why) { $why } else { 'no answer' }), (Get-ConnectionHint $why)) }
    }
    if ($User -eq 'UnknownUser') {
        # the kit works, but IRIS ignores the password: a warning with a one-click fix, not a failure
        return @{ Level = 'WARN'; Message = "logged in as UnknownUser (IRIS accepts /api/atelier without a password). Works, but to log in as your user run secure-atelier.cmd" }
    }
    if ($Expected -and ($User -ne $Expected)) {
        return @{ Level = 'WARN'; Message = "logged in as $User (settings.json says $Expected)" }
    }
    return @{ Level = 'OK'; Message = "logged in as $User" }
}

# End-to-end check: the binary can reach IRIS through the pool entry and authenticate.
# Returns the IRIS user name, or $null on failure.
function Test-IadConnection {
    param([string]$Exe = $ExePath)
    $argsJson = '{"server":"' + $ServerName + '","query":"SELECT USER AS U"}'
    # Build the command line ourselves: PowerShell 5.1 and 7 quote native arguments differently,
    # and a JSON argument with spaces and quotes breaks in 5.1.
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = 'tool iris_query --args "' + $argsJson.Replace('"', '\"') + '"'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $p = [Diagnostics.Process]::Start($psi)
    $stdout = $p.StandardOutput.ReadToEnd()
    $stderr = $p.StandardError.ReadToEnd()
    $p.WaitForExit()
    $json = Get-LastJson -Lines ($stdout -split "`r?`n")
    if ($json -and $json.PSObject.Properties['rows'] -and $json.rows.Count -gt 0) { $script:IadLastError = ''; return [string]$json.rows[0].U }
    # keep the real reason for the failure message
    $reason = ''
    if ($json) {
        foreach ($k in 'error_code', 'error') { if ($json.PSObject.Properties[$k] -and $json.$k) { $reason += ([string]$json.$k + ' ') } }
    }
    if (-not $reason) {
        $last = ($stderr -split "`r?`n" | Where-Object { $_ -match '\S' -and $_ -notmatch 'not valid JSON' } | Select-Object -Last 1)
        if (-not $last) { $last = ($stdout -split "`r?`n" | Where-Object { $_ -match '\S' } | Select-Object -Last 1) }
        $reason = [string]$last
    }
    $script:IadLastError = $reason.Trim()
    return $null
}

# IRIS instances installed on this PC (from "iris list"): Name, Dir, Version, WebPort, Running
function Get-LocalIrisInstances {
    $exe = Get-ChildItem 'C:\InterSystems\*\bin\iris.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $exe) { return @() }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $exe.FullName; $psi.Arguments = 'list'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    try { $p = [Diagnostics.Process]::Start($psi); $text = $p.StandardOutput.ReadToEnd(); $null = $p.StandardError.ReadToEnd(); $p.WaitForExit() } catch { return @() }
    $out = @()
    foreach ($block in ($text -split "(?m)^Instance ")) {
        if ($block -notmatch "^'([^']+)'") { continue }
        $name = $Matches[1]
        $o = [ordered]@{ Name = $name; Dir = ''; Version = ''; WebPort = 0; Running = $false }
        if ($block -match "directory:\s*'([^']+)'") { $o.Dir = $Matches[1] }
        if ($block -match "versionid:\s*'([^']+)'") { $o.Version = $Matches[1] }
        if ($block -match 'WebServer port\s*=\s*(\d+)') { $o.WebPort = [int]$Matches[1] }
        if ($block -match "status\s*:\s*'running") { $o.Running = $true }
        $out += [pscustomobject]$o
    }
    return $out
}

# Turns the iad error into a hint the user can act on
function Get-ConnectionHint {
    param([string]$Reason)
    $s = $Settings.Server
    if ($Reason -match 'SERVER_NOT_FOUND') {
        return ("server '{0}' is not registered for iad: run setup.cmd (it writes %APPDATA%\iris-agentic-dev\servers.json)" -f $s.Name)
    }
    if ($Reason -match '401|Unauthorized|password|credential|keychain|Server Manager') {
        return ("the password for '{0}' is wrong or not saved: in VS Code open InterSystems Server Manager, right-click '{1}' > Reconnect (or Set password), then run status again" -f $s.Username, $s.Name)
    }
    if ($Reason -match 'refused|UNREACHABLE|timed out|timeout|connect|No IRIS|error sending request|HTTP error|dns|resolve') {
        $msg = ("IRIS does not answer at {0}://{1}:{2}." -f $s.Scheme, $s.Host, $s.Port)
        $inst = @(Get-LocalIrisInstances)
        if ($inst.Count -gt 0) {
            $msg += ' IRIS on this PC: ' + (($inst | ForEach-Object { '{0} ({1}, web port {2}, {3})' -f $_.Name, $_.Version, $_.WebPort, $(if ($_.Running) { 'running' } else { 'STOPPED' }) }) -join '; ') + '.'
            $match = $inst | Where-Object { $_.WebPort -eq [int]$s.Port } | Select-Object -First 1
            $up = @($inst | Where-Object { $_.Running })
            if ($match -and -not $match.Running) { $msg += (" Start '{0}' (IRIS tray icon > Start, or 'iris start {0}' as administrator)." -f $match.Name) }
            elseif (-not $match -and $up.Count -gt 0) { $msg += (" No IRIS uses port {0}: set Server.Port in config\settings.json to the right web port (e.g. {1}), then run setup.cmd." -f $s.Port, $up[0].WebPort) }
        } elseif ($s.Host -match '^(localhost|127\.0\.0\.1)$') {
            $msg += ' No IRIS installation was found under C:\InterSystems on this PC.'
        } else {
            $msg += ' Check the server is up and reachable from this PC.'
        }
        return $msg
    }
    if ($Reason -match 'namespace|NAMESPACE') {
        return ("namespace '{0}' was not found: fix Server.Namespace in config\settings.json" -f $s.Namespace)
    }
    return 'see the reason above; check IRIS is running and the Server Manager password is saved'
}
