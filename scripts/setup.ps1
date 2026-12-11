<#
.SYNOPSIS
  One-shot setup of iris-agentic-dev for Claude Code (safe to run again: it only adds what is missing).

.DESCRIPTION
  1. Binary            : installs InitialVersion (checksum verified) if missing.
  2. Operator config   : ~/.iris-agentic-dev.toml (read-only policy) from config\iris-agentic-dev.toml.
  3. Server pool       : %APPDATA%\iris-agentic-dev\servers.json, entry with credential = server-manager.
  4. Server Manager shim: ~/.config/Cursor/User/settings.json (iad cannot read VS Code's JSONC settings).
  5. Claude Code MCP   : registers the server for the ClaudeProjectPath project.
  6. Skills            : installs the skills listed in settings.json.
  7. Verify            : connects to IRIS and prints the authenticated user.
  No password is written anywhere: iad reads it from VS Code Server Manager.

.PARAMETER VerifyOnly  Only run the checks (step 7 plus a status of steps 1-6).
.PARAMETER Force       Overwrite existing config files (a timestamped backup is kept).
#>
param([switch]$VerifyOnly, [switch]$Force)
. (Join-Path $PSScriptRoot 'common.ps1')

$stamp = Get-Date -Format 'yyyyMMddHHmmss'
$script:setupProblems = 0
$s = $Settings.Server

function Write-FileIfNeeded {
    # -Owned: the file is generated from config\settings.json, so it follows settings.json (backup kept)
    param([string]$Path, [string]$Content, [string]$Label, [switch]$Json, [switch]$Owned)
    if (Test-Path $Path) {
        $existing = Get-Content -Raw -Encoding UTF8 $Path
        $same = ($existing.Trim() -eq $Content.Trim())
        if ($Json -and -not $same) {
            # compare JSON by content, not formatting
            try { $same = (($existing | ConvertFrom-Json | ConvertTo-Json -Depth 10 -Compress) -eq ($Content | ConvertFrom-Json | ConvertTo-Json -Depth 10 -Compress)) } catch {}
        }
        if ($same) { Write-Log "$Label : up to date ($Path)" 'OK'; return }
        if ($VerifyOnly) { Write-Log "$Label : differs from config\settings.json; run setup to update ($Path)" 'WARN'; return }
        if (-not ($Force -or $Owned)) { Write-Log "$Label : exists and differs, left as is (use -Force to replace) ($Path)" 'WARN'; return }
        Copy-FileSafe $Path ($Path + '.bak-' + $stamp)
    }
    if ($VerifyOnly) { Write-Log "$Label : missing ($Path)" 'WARN'; return }
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    # UTF-8 without BOM (iad and Claude Code expect plain UTF-8)
    [IO.File]::WriteAllText($Path, $Content, (New-Object Text.UTF8Encoding($false)))
    Write-Log "$Label : written ($Path)" 'OK'
}

try {
    Write-Log '=== iris-agentic-dev setup ==='

    # 1. binary --------------------------------------------------------------
    if (Test-Path $ExePath) {
        Write-Log ("1. Binary: {0} ({1})" -f (Get-IadVersion), $ExePath) 'OK'
    } elseif ($VerifyOnly) {
        Write-Log '1. Binary: missing' 'WARN'
    } else {
        Write-Log ("1. Binary: installing {0}" -f $Settings.InitialVersion)
        & (Join-Path $PSScriptRoot 'update.ps1') -Version $Settings.InitialVersion
        if (-not (Test-Path $ExePath)) { throw 'Binary install failed (see log).' }
    }

    # 2. operator config -----------------------------------------------------
    $toml = Get-Content -Raw -Encoding UTF8 (Join-Path $ConfigDir 'iris-agentic-dev.toml')
    $toml = $toml.Replace('[policy.SERVER_NAME]', '[policy.' + $s.Name + ']')
    Write-FileIfNeeded -Path (Join-Path $HOME '.iris-agentic-dev.toml') -Content $toml -Label '2. Operator config'

    # 3. server pool (no password: credential = server-manager) --------------
    $servers = [ordered]@{
        version = 1
        servers = [ordered]@{
            $s.Name = [ordered]@{
                host = $s.Host; port = [int]$s.Port; namespace = $s.Namespace; username = $s.Username
                scheme = $s.Scheme; description = 'local dev IRIS (password from VS Code Server Manager)'; credential = 'server-manager'
            }
        }
        default = $s.Name
    }
    # keep any other servers already registered for iad; only this server's entry follows settings.json
    $serversPath = Join-Path $env:APPDATA 'iris-agentic-dev\servers.json'
    if (Test-Path $serversPath) {
        try {
            $cur = Get-Content -Raw -Encoding UTF8 $serversPath | ConvertFrom-Json
            if ($cur.PSObject.Properties['servers'] -and $cur.servers) {
                foreach ($prop in $cur.servers.PSObject.Properties) {
                    if ($prop.Name -ne $s.Name) { $servers.servers[$prop.Name] = $prop.Value }
                }
            }
        } catch {}
    }
    Write-FileIfNeeded -Path $serversPath -Content ($servers | ConvertTo-Json -Depth 5) -Label '3. Server pool' -Json -Owned

    # 4. Server Manager shim -------------------------------------------------
    $shimPath = Join-Path $HOME '.config\Cursor\User\settings.json'
    $shim = [ordered]@{
        _comment = 'Shim for iris-agentic-dev: strict-JSON copy of intersystems.servers from VS Code settings (iad cannot parse JSONC). No password here; iad reads it from VS Code Server Manager storage.'
        'intersystems.servers' = [ordered]@{
            '/default' = $s.Name
            $s.Name = [ordered]@{
                webServer = [ordered]@{ scheme = $s.Scheme; host = $s.Host; port = [int]$s.Port }
                username = $s.Username; description = ($s.Name + ' instance')
            }
        }
    }
    if ((Test-Path $shimPath) -and -not ((Get-Content -Raw $shimPath) -match 'Shim for iris-agentic-dev')) {
        Write-Log "4. Server Manager shim: $shimPath is a real Cursor settings file; not touched. Add intersystems.servers there by hand." 'WARN'
    } else {
        Write-FileIfNeeded -Path $shimPath -Content ($shim | ConvertTo-Json -Depth 6) -Label '4. Server Manager shim' -Json -Owned
    }

    # 5. Claude Code MCP registration ---------------------------------------
    $mcpEnv = @{ IRIS_SERVER_NAME = $s.Name }
    $claudeCli = Get-Command claude -ErrorAction SilentlyContinue
    $claudeJson = Get-ClaudeJsonPath
    $registered = $false
    if (Test-Path $claudeJson) { $registered = [bool](Select-String -Path $claudeJson -SimpleMatch '"iris-agentic-dev"' -Quiet) }
    if ($registered) {
        # the kit folder may have been moved: make every entry point at this folder's exe
        $stale = @(Get-ClaudeMcpCommands -Path $claudeJson | Where-Object { (ConvertTo-PathKey $_) -ne (ConvertTo-PathKey $ExePath) })
        if ($stale.Count -eq 0) {
            Write-Log '5. Claude Code MCP: registered (path OK)' 'OK'
        } elseif ($VerifyOnly) {
            Write-Log ("5. Claude Code MCP: points to an old location ({0}); run setup to fix" -f ($stale -join ', ')) 'WARN'
        } else {
            Copy-FileSafe $claudeJson ($claudeJson + '.bak-' + $stamp)
            $n = Repair-ClaudeMcpPath -Path $claudeJson -NewExe $ExePath
            $oldList = (@($stale | Select-Object -Unique) -join ', ')
            Write-Log ("5. Claude Code MCP: {0} entr(y/ies) moved from {1} to {2} (backup kept). Restart Claude Code." -f $n, $oldList, $ExePath) 'OK'
        }
    } elseif ($VerifyOnly) {
        Write-Log '5. Claude Code MCP: not registered' 'WARN'
    } elseif ($claudeCli) {
        if ($Settings.ClaudeProjectPath) {
            Push-Location $Settings.ClaudeProjectPath
            & claude mcp add iris-agentic-dev --scope local -e ('IRIS_SERVER_NAME=' + $s.Name) -- $ExePath mcp
            Pop-Location
        } else {
            & claude mcp add iris-agentic-dev --scope user -e ('IRIS_SERVER_NAME=' + $s.Name) -- $ExePath mcp
        }
        Write-Log '5. Claude Code MCP: registered with the claude CLI' 'OK'
    } else {
        $entryJson = '{"type": "stdio", "command": "' + $ExePath.Replace('\', '/') + '", "args": ["mcp"], "env": {"IRIS_SERVER_NAME": "' + $s.Name + '"}}'
        try {
            if (-not (Test-Path $claudeJson)) {
                # Claude Code has not created its config yet (never started on this PC, or only the
                # Claude chat app is used). Create it with just the user-scope MCP server; Claude Code
                # keeps this entry and adds its own settings the first time it starts.
                [IO.File]::WriteAllText($claudeJson, ('{' + "`n" + '  "mcpServers": {' + "`n" + '    "iris-agentic-dev": ' + $entryJson + "`n" + '  }' + "`n" + '}' + "`n"), (New-Object Text.UTF8Encoding($false)))
                $note = ''; if ($Settings.ClaudeProjectPath) { $note = ' (for all projects: the project-only setting needs Claude Code to have opened that project first)' }
                Write-Log ("5. Claude Code MCP: {0} did not exist; created it with the MCP server{1}" -f $claudeJson, $note) 'OK'
            } else {
                Copy-FileSafe $claudeJson ($claudeJson + '.bak-' + $stamp)
                # empty ClaudeProjectPath = every project (top-level mcpServers); otherwise that project only
                Add-ClaudeMcpServer -Path $claudeJson -ServerKey 'iris-agentic-dev' -EntryJson $entryJson -ProjectKey $Settings.ClaudeProjectPath
                $scopeLabel = '(all projects)'; if ($Settings.ClaudeProjectPath) { $scopeLabel = $Settings.ClaudeProjectPath }
                Write-Log ("5. Claude Code MCP: registered in {0} for {1} (backup kept)" -f $claudeJson, $scopeLabel) 'OK'
            }
        } catch {
            # do not stop the rest of the setup (skills, IRIS check) because of this step
            Write-Log ("5. Claude Code MCP: NOT registered: {0}" -f $_.Exception.Message) 'ERROR'
            $script:setupProblems++
        }
    }

    # 6. skills --------------------------------------------------------------
    if ($Settings.Skills.Count -gt 0) {
        $missing = @($Settings.Skills | Where-Object { -not (Test-SkillInstalled $_) })
        if ($missing.Count -eq 0) {
            Write-Log ("6. Skills: all installed in {0}" -f $ClaudeSkillDir) 'OK'
        } elseif ($VerifyOnly) {
            Write-Log ("6. Skills: missing {0}" -f ($missing -join ', ')) 'WARN'
        } else {
            $failed = @(Install-Skills -Names $missing)
            if ($failed.Count -eq 0) { Write-Log ("6. Skills installed in {0}: {1}" -f $ClaudeSkillDir, ($missing -join ', ')) 'OK' }
            else { Write-Log ("6. Skills FAILED: {0}" -f ($failed -join ', ')) 'ERROR' }
        }
    }

    # 7. verify --------------------------------------------------------------
    $user = Test-IadConnection
    $login = Get-LoginAssessment -User $user
    if (-not $user) { Write-Log ('7. IRIS connection: ' + $login.Message) 'ERROR' }
    elseif ($login.Level -eq 'OK') { Write-Log ("7. IRIS connection: OK, authenticated as {0} ({1}:{2}/{3})" -f $user, $s.Host, $s.Port, $s.Namespace) 'OK' }
    else { Write-Log ("7. IRIS connection: connected, but {0}" -f $login.Message) 'WARN' }

    # 8. auto-update task follows the kit folder (schedule is kept) ----------
    $taskScript = Get-AutoUpdateTaskScript
    $myUpdate = Join-Path $PSScriptRoot 'update.ps1'
    if ($null -eq $taskScript) {
        Write-Log '8. Auto-update: not enabled (auto-update.cmd turns it on)'
    } elseif ((ConvertTo-PathKey $taskScript) -eq (ConvertTo-PathKey $myUpdate)) {
        Write-Log '8. Auto-update: enabled (path OK)' 'OK'
    } elseif ($VerifyOnly) {
        Write-Log ("8. Auto-update: runs an old location ({0}); run setup to fix" -f $taskScript) 'WARN'
    } else {
        $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $myUpdate + '"')
        Set-ScheduledTask -TaskName $AutoUpdateTaskName -Action $action | Out-Null
        Write-Log ("8. Auto-update: task moved from {0} to {1} (schedule kept)" -f $taskScript, $myUpdate) 'OK'
    }

    if ($script:setupProblems -gt 0) { Write-Log ('=== done with {0} problem(s): see the [ERROR] lines above ===' -f $script:setupProblems) 'ERROR'; exit 1 }
    Write-Log '=== done. Restart Claude Code to load the MCP server. ==='
    exit 0
}
catch {
    Write-Log $_.Exception.Message 'ERROR'
    exit 1
}
