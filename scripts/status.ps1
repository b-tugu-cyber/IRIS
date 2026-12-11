<#
.SYNOPSIS
  One-screen health check of the iris-agentic-dev kit. Changes nothing.
  Exit code: 0 = all OK, 1 = something needs attention.
#>
. (Join-Path $PSScriptRoot 'common.ps1')

$problems = 0
function Show {
    param([string]$Label, [bool]$Ok, [string]$Detail, [switch]$InfoOnly)
    $mark = '[OK]  '; $color = 'Green'
    if (-not $Ok) {
        if ($InfoOnly) { $mark = '[--]  '; $color = 'Yellow' } else { $mark = '[NG]  '; $color = 'Red'; $script:problems++ }
    }
    Write-Host ($mark + $Label.PadRight(22) + $Detail) -ForegroundColor $color
}

Write-Host ''
Write-Host '=== iris-agentic-dev status ===' -ForegroundColor Cyan

# 1. binary
$ver = Get-IadVersion
Show 'Binary' ($ver -ne $null) $(if ($ver) { "v$ver" } else { "missing: run setup.cmd" })

# 2. IRIS connection (the real end-to-end test)
$user = $null
if ($ver) { $user = Test-IadConnection }
$login = Get-LoginAssessment -User $user
$where = " ($($Settings.Server.Host):$($Settings.Server.Port)/$($Settings.Server.Namespace))"
if ($login.Level -eq 'OK') {
    Show 'IRIS connection' $true ($login.Message + $where)
    # record the successful check so an older error in the log no longer counts as current
    Add-Content -Path $LogFile -Encoding UTF8 -Value ('{0} [OK] status: IRIS login OK as {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $user)
}
elseif ($login.Level -eq 'WARN') { Show 'IRIS connection' $false ($login.Message + $where) -InfoOnly }
else { Show 'IRIS connection' $false $login.Message }

# 3. config files
Show 'Policy file' (Test-Path (Join-Path $HOME '.iris-agentic-dev.toml')) '~/.iris-agentic-dev.toml'
Show 'Server pool' (Test-Path (Join-Path $env:APPDATA 'iris-agentic-dev\servers.json')) '%APPDATA%\iris-agentic-dev\servers.json'
$cj = Get-ClaudeJsonPath
$mcpCmds = @(); try { $mcpCmds = @(Get-ClaudeMcpCommands -Path $cj) } catch {}
$staleCmds = @($mcpCmds | Where-Object { (ConvertTo-PathKey $_) -ne (ConvertTo-PathKey $ExePath) } | Select-Object -Unique)
if ($mcpCmds.Count -eq 0) { Show 'Claude Code MCP' $false 'not registered -> run setup.cmd' }
elseif ($staleCmds.Count -gt 0) { Show 'Claude Code MCP' $false ('points to old location ' + ($staleCmds -join ', ') + ' -> run setup.cmd') }
else { Show 'Claude Code MCP' $true ("registered ({0} entr{1}, path OK)" -f $mcpCmds.Count, $(if ($mcpCmds.Count -eq 1) { 'y' } else { 'ies' })) }

# 4. skills
if ($ver) {
    $missing = @($Settings.Skills | Where-Object { -not (Test-SkillInstalled $_) })
    Show 'Skills' ($missing.Count -eq 0) $(if ($missing.Count -eq 0) { "$($Settings.Skills.Count) installed (~/.claude/skills)" } else { 'missing: ' + ($missing -join ', ') + ' -> run setup.cmd' })
}

# 5. last update result (from the log)
$logs = Get-ChildItem -Path $LogDir -Filter 'iad-*.log' -ErrorAction SilentlyContinue | Sort-Object Name -Descending
$lastErr = $null; $lastOk = $null; $lastAnyOk = $null
foreach ($lf in $logs) {
    $lines = Get-Content $lf.FullName -Encoding UTF8
    if (-not $lastErr)   { $lastErr   = $lines | Where-Object { $_ -match '\[ERROR\]' } | Select-Object -Last 1 }
    if (-not $lastOk)    { $lastOk    = $lines | Where-Object { $_ -match 'Already up to date|Installed .* -> |waiting' } | Select-Object -Last 1 }
    if (-not $lastAnyOk) { $lastAnyOk = $lines | Where-Object { $_ -match '\[OK\]' } | Select-Object -Last 1 }
}
if ($lastOk) { Show 'Last update check' $true $lastOk.Substring(0, [Math]::Min(100, $lastOk.Length)) }
else { Show 'Last update check' $false 'no update has run yet' -InfoOnly }
# an error only counts while nothing has succeeded since it was logged
if ($lastErr -and ((-not $lastAnyOk) -or ($lastErr.Substring(0, 19) -gt $lastAnyOk.Substring(0, 19)))) {
    Show 'Last error' $false $lastErr.Substring(0, [Math]::Min(110, $lastErr.Length))
}

# 6. auto-update task
$task = $null
try { $task = Get-ScheduledTask -TaskName $AutoUpdateTaskName -ErrorAction Stop } catch {}
if ($task) {
    $taskScript = Get-AutoUpdateTaskScript
    if ((ConvertTo-PathKey $taskScript) -ne (ConvertTo-PathKey (Join-Path $PSScriptRoot 'update.ps1'))) {
        Show 'Auto-update path' $false ("task runs {0} -> run setup.cmd" -f $taskScript)
    }
    $info = Get-ScheduledTaskInfo -TaskName $AutoUpdateTaskName
    $res = $info.LastTaskResult
    $lastRun = 'never'
    if ($info.LastRunTime -and $info.LastRunTime.Year -gt 2000) { $lastRun = $info.LastRunTime.ToString('yyyy-MM-dd HH:mm') }
    # 267011 = task has not run yet
    $ok = ($task.State -ne 'Disabled') -and (($res -eq 0) -or ($res -eq 267011))
    Show 'Auto-update task' $ok ("{0}, last run {1} (result {2}), next {3:yyyy-MM-dd HH:mm}" -f $task.State, $lastRun, $res, $info.NextRunTime)
} else {
    Show 'Auto-update task' $false 'not enabled (run auto-update.cmd to turn on)' -InfoOnly
}

Write-Host ''
if ($problems -eq 0) { Write-Host 'RESULT: ALL OK' -ForegroundColor Green; exit 0 }
Write-Host ("RESULT: {0} problem(s). Details: {1}" -f $problems, $LogFile) -ForegroundColor Red
exit 1
