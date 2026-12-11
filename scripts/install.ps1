<#
.SYNOPSIS
  Install, upgrade or repair the iris-agentic-dev kit on this PC. Safe to run on a PC that already has it.

.DESCRIPTION
  0. Finds earlier installs of the kit in other folders (from the Claude Code MCP registration and the
     auto-update task) and, on first run in this folder, carries their config\settings.json over.
  1. Checks the binary (runs, SHA256 matches); downloads it again if missing or broken.
  2. Runs setup: recreates missing files, re-points the MCP registration and the auto-update task to
     this folder, installs missing skills, checks the IRIS login.
  3. Runs update: installs a newer release when one is old enough (MinReleaseAgeDays).
  4. Turns weekly auto-update on (unless -NoAutoUpdate; an existing schedule is kept).
  5. Shows status.

.PARAMETER Reinstall     Download the binary again, rewrite the config files (backups kept) and reinstall the skills.
.PARAMETER NoAutoUpdate  Do not turn on weekly auto-update.
#>
param([switch]$Reinstall, [switch]$NoAutoUpdate)
$ErrorActionPreference = 'Stop'

$kit = Split-Path -Parent $PSScriptRoot
$taskNameConst = 'iris-agentic-dev auto-update'
function Get-PathKey([string]$p) { if (-not $p) { return '' } return $p.Replace('/', '\').TrimEnd('\').ToLowerInvariant() }

#---------------------------------------------------------------- 0. earlier installs
$oldKits = @()
$cj = Join-Path $HOME '.claude.json'
if ($env:CLAUDE_CONFIG_DIR) { $cj = Join-Path $env:CLAUDE_CONFIG_DIR '.claude.json' }
if (Test-Path $cj) {
    try {
        $d = [IO.File]::ReadAllText($cj, [Text.Encoding]::UTF8) | ConvertFrom-Json   # read only
        $holders = @($d)
        if ($d.PSObject.Properties['projects']) { $holders += @($d.projects.PSObject.Properties | ForEach-Object { $_.Value }) }
        foreach ($h in $holders) {
            if ($h -and $h.PSObject.Properties['mcpServers'] -and $h.mcpServers -and $h.mcpServers.PSObject.Properties['iris-agentic-dev']) {
                $cmd = [string]$h.mcpServers.'iris-agentic-dev'.command
                if ($cmd) { $oldKits += [IO.Path]::GetDirectoryName($cmd.Replace('/', '\')) }
            }
        }
    } catch {}
}
try {
    $t = Get-ScheduledTask -TaskName $taskNameConst -ErrorAction Stop
    $a = [string]($t.Actions | Select-Object -First 1).Arguments
    if ($a -match '-File\s+"([^"]+)"') { $oldKits += (Split-Path -Parent (Split-Path -Parent $Matches[1])) }
} catch {}
$oldKits = @($oldKits | Where-Object { $_ -and ((Get-PathKey $_) -ne (Get-PathKey $kit)) } | Sort-Object -Unique)

Write-Host ''
Write-Host '=== iris-agentic-dev install / repair ===' -ForegroundColor Cyan
if ($oldKits.Count -gt 0) {
    Write-Host ("Earlier install found in: {0}" -f ($oldKits -join ', ')) -ForegroundColor Yellow
    $mySettings = Join-Path $kit 'config\settings.json'
    if (-not (Test-Path $mySettings)) {
        $src = $oldKits | Where-Object { Test-Path (Join-Path $_ 'config\settings.json') } | Select-Object -First 1
        if ($src) {
            [IO.File]::WriteAllBytes($mySettings, [IO.File]::ReadAllBytes((Join-Path $src 'config\settings.json')))
            Write-Host ("Settings carried over from {0}" -f $src) -ForegroundColor Cyan
        }
    }
}

# common.ps1 auto-detects the server when config\settings.json still does not exist
. (Join-Path $PSScriptRoot 'common.ps1')
if ($oldKits.Count -gt 0) { Write-Log ("Earlier install(s): {0} -> moving registrations to {1}" -f ($oldKits -join ', '), $KitRoot) }

try {
    #---------------------------------------------------------------- 1. binary
    $problem = Test-IadBinary
    if ($Reinstall -or $problem) {
        $why = 'reinstall requested'; if ($problem) { $why = $problem }
        $v = Get-IadVersion
        $target = [string]$Settings.InitialVersion; if ($v -and -not $problem) { $target = [string]$v }
        Write-Log ("Binary: {0} -> downloading {1} again" -f $why, $target) 'WARN'
        & (Join-Path $PSScriptRoot 'update.ps1') -Version $target
        $problem = Test-IadBinary
        if ($problem) { throw "Binary is still not usable: $problem" }
    } else {
        Write-Log ("Binary: v{0} OK (runs, SHA256 matches)" -f (Get-IadVersion)) 'OK'
    }

    #---------------------------------------------------------------- 2. setup / repair
    if ($Reinstall) {
        # remove only the skills this kit manages, so setup installs fresh copies
        foreach ($sk in $Settings.Skills) {
            $f = Join-Path $ClaudeSkillDir ($sk + '\SKILL.md')
            if ((Test-Path $f) -and (Select-String -Path $f -SimpleMatch 'managed_by: "iris-agentic-dev"' -Quiet)) { Remove-Item -Recurse -Force (Split-Path -Parent $f) }
        }
        & (Join-Path $PSScriptRoot 'setup.ps1') -Force
    } else {
        & (Join-Path $PSScriptRoot 'setup.ps1')
    }
    if ($LASTEXITCODE -ne 0) { throw "setup failed (exit $LASTEXITCODE): see $LogFile" }

    #---------------------------------------------------------------- 3. update
    & (Join-Path $PSScriptRoot 'update.ps1')

    #---------------------------------------------------------------- 4. auto-update
    if ($NoAutoUpdate) {
        Write-Log 'Auto-update: not changed (-NoAutoUpdate)'
    } elseif ($null -ne (Get-AutoUpdateTaskScript)) {
        Write-Log 'Auto-update: already enabled (schedule kept)' 'OK'
    } else {
        & (Join-Path $PSScriptRoot 'auto-update.ps1')
    }

    #---------------------------------------------------------------- 5. leftovers + status
    foreach ($o in $oldKits) {
        if (Test-Path $o) {
            Write-Log ("The earlier kit folder {0} is no longer used. Delete it when you are sure (it is not deleted automatically)." -f $o) 'WARN'
        }
    }
    & (Join-Path $PSScriptRoot 'status.ps1')
    exit $LASTEXITCODE
}
catch {
    Write-Log $_.Exception.Message 'ERROR'
    exit 1
}
