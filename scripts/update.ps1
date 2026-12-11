<#
.SYNOPSIS
  Safely updates iris-agentic-dev to the latest GitHub release.

.DESCRIPTION
  1. Reads the latest (non-pre) release from GitHub.
  2. Waits until the release is at least MinReleaseAgeDays old (settings.json) unless -Force.
  3. Downloads the Windows binary and SHA256SUMS, and verifies the checksum.
  4. Smoke-tests the new binary (version, tool list, and an IRIS query when the current one works).
  5. Swaps it in (a running exe can be renamed on Windows, so open MCP sessions are not broken),
     keeps the previous binary as a backup, and refreshes the installed skills.

.PARAMETER CheckOnly  Only report whether an update is available.
.PARAMETER Force      Ignore the release-age wait.
.PARAMETER Version    Install a specific version (e.g. 1.7.2) instead of the latest.
.PARAMETER Rollback   Restore the most recent backup binary.
#>
param(
    [switch]$CheckOnly,
    [switch]$Force,
    [string]$Version,
    [switch]$Rollback
)
. (Join-Path $PSScriptRoot 'common.ps1')

function Get-Backups {
    Get-ChildItem -Path $KitRoot -Filter ($Settings.AssetName + '.bak-*') -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending
}

try {
    #---------------------------------------------------------------- rollback
    if ($Rollback) {
        $bak = Get-Backups | Select-Object -First 1
        if (-not $bak) { Write-Log 'No backup to roll back to.' 'ERROR'; exit 1 }
        $cur = Get-IadVersion
        $broken = $ExePath + '.rolledback-' + (Get-Date -Format 'yyyyMMddHHmmss')
        if (Test-Path $ExePath) { Rename-Item -Path $ExePath -NewName (Split-Path -Leaf $broken) }
        Copy-Item -Path $bak.FullName -Destination $ExePath
        Write-Log ("Rolled back {0} -> {1} (from {2})" -f $cur, (Get-IadVersion), $bak.Name) 'OK'
        exit 0
    }

    #---------------------------------------------------------------- kit self-update (git pull)
    $selfUpdate = $true
    if ($Settings.PSObject.Properties['SelfUpdateKit']) { $selfUpdate = [bool]$Settings.SelfUpdateKit }
    $git = Get-Command git -ErrorAction SilentlyContinue
    if ($selfUpdate -and $git -and (Test-Path (Join-Path $KitRoot '.git')) -and -not $Version) {
        $before = (& git -C $KitRoot rev-parse --short HEAD 2>$null)
        $pull = (& git -C $KitRoot pull --ff-only --quiet 2>&1) | Out-String
        $after = (& git -C $KitRoot rev-parse --short HEAD 2>$null)
        if ($LASTEXITCODE -ne 0) { Write-Log ("Kit self-update skipped (git pull failed: {0})" -f $pull.Trim()) 'WARN' }
        elseif ($before -ne $after) { Write-Log ("Kit scripts updated {0} -> {1} (used from the next run)" -f $before, $after) 'OK' }
        else { Write-Log 'Kit scripts: up to date' }
    }

    #---------------------------------------------------------------- release info
    $current = Get-IadVersion
    $api = 'https://api.github.com/repos/' + $Settings.Repo + '/releases/'
    if ($Version) { $api += 'tags/v' + $Version.TrimStart('v') } else { $api += 'latest' }
    $headers = @{ 'User-Agent' = 'iad-kit-updater'; 'Accept' = 'application/vnd.github+json' }
    $release = Invoke-RestMethod -Uri $api -Headers $headers -UseBasicParsing

    if ($release.draft -or $release.prerelease) { Write-Log ("Release {0} is a draft/prerelease: skipped." -f $release.tag_name) 'WARN'; exit 0 }
    $target = [version]($release.tag_name.TrimStart('v'))
    $published = [datetime]$release.published_at
    $ageDays = [math]::Floor(((Get-Date).ToUniversalTime() - $published.ToUniversalTime()).TotalDays)
    Write-Log ("Installed: {0}  Latest: {1} (published {2:yyyy-MM-dd}, {3} days ago)" -f $current, $target, $published, $ageDays)

    if (($current -ne $null) -and ($target -le $current) -and (-not $Version)) { Write-Log 'Already up to date.' 'OK'; exit 0 }
    if ((-not $Force) -and (-not $Version) -and ($ageDays -lt [int]$Settings.MinReleaseAgeDays)) {
        Write-Log ("Release is newer than {0} days: waiting (use -Force to install now)." -f $Settings.MinReleaseAgeDays) 'WARN'
        exit 0
    }
    if ($CheckOnly) { Write-Log ("Update available: {0} -> {1}" -f $current, $target) 'OK'; exit 0 }

    #---------------------------------------------------------------- download + verify
    $asset = $release.assets | Where-Object { $_.name -eq $Settings.AssetName } | Select-Object -First 1
    $sums  = $release.assets | Where-Object { $_.name -eq 'SHA256SUMS' } | Select-Object -First 1
    if (-not $asset -or -not $sums) { throw "Release $($release.tag_name) has no $($Settings.AssetName) or SHA256SUMS." }

    $dl = Join-Path $KitRoot ('download\' + $release.tag_name)
    New-Item -ItemType Directory -Force -Path $dl | Out-Null
    $newExe  = Join-Path $dl $Settings.AssetName
    $sumFile = Join-Path $dl 'SHA256SUMS'
    Write-Log ("Downloading {0} ({1:N1} MB)" -f $asset.name, ($asset.size / 1MB))
    $prevPref = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $newExe -UseBasicParsing -Headers $headers
    Invoke-WebRequest -Uri $sums.browser_download_url  -OutFile $sumFile -UseBasicParsing -Headers $headers
    $ProgressPreference = $prevPref

    $expected = $null
    foreach ($line in Get-Content $sumFile) {
        $parts = $line -split '\s+', 2
        if ($parts.Count -eq 2 -and $parts[1].TrimStart('*').Trim() -eq $Settings.AssetName) { $expected = $parts[0].ToLower() }
    }
    if (-not $expected) { throw 'SHA256SUMS has no line for the Windows binary.' }
    $actual = (Get-FileHash -Algorithm SHA256 -Path $newExe).Hash.ToLower()
    if ($actual -ne $expected) { Remove-Item $newExe -Force; throw "SHA256 mismatch: expected $expected, got $actual. Download removed." }
    Write-Log ("SHA256 verified: {0}" -f $actual) 'OK'

    #---------------------------------------------------------------- smoke test
    $newVer = Get-IadVersion -Exe $newExe
    if ($newVer -ne $target) { throw "New binary reports version $newVer, expected $target." }
    $toolCount = @(Invoke-Iad -Exe $newExe -Arguments @('tool', '--list')).Count
    if ($toolCount -lt 30) { throw "New binary lists only $toolCount tools." }
    $oldUser = $null
    if (Test-Path $ExePath) { $oldUser = Test-IadConnection -Exe $ExePath }
    if ($oldUser) {
        $newUser = Test-IadConnection -Exe $newExe
        if ($newUser -ne $oldUser) { throw "New binary failed the IRIS check (old: $oldUser, new: '$newUser'). Not installed." }
        Write-Log ("IRIS check passed as {0}" -f $newUser) 'OK'
    } elseif (Test-Path $ExePath) {
        Write-Log 'IRIS not reachable with the current binary: IRIS check skipped.' 'WARN'
    } else {
        Write-Log 'First install: the IRIS check runs at the end of setup.'
    }

    #---------------------------------------------------------------- swap
    if (Test-Path $ExePath) {
        $bakName = $Settings.AssetName + '.bak-' + $current + '-' + (Get-Date -Format 'yyyyMMddHHmmss')
        Rename-Item -Path $ExePath -NewName $bakName
    }
    # Move (same volume: no data copy) with retries: antivirus often holds a freshly downloaded exe
    # for a few seconds, which makes the copy fail ("The parameter is incorrect" / file in use).
    Invoke-WithRetry -What 'place the new binary' -Action { Move-Item -Path $newExe -Destination $ExePath -Force }
    Copy-Item -Path $sumFile -Destination (Join-Path $KitRoot 'SHA256SUMS') -Force
    Write-Log ("Installed {0} -> {1}" -f $current, (Get-IadVersion)) 'OK'

    # keep only the newest backups (old ones may still be locked by running MCP sessions)
    Get-Backups | Select-Object -Skip ([int]$Settings.KeepBackups) | ForEach-Object {
        try { Remove-Item $_.FullName -Force; Write-Log ("Removed old backup {0}" -f $_.Name) } catch { Write-Log ("Backup {0} is in use; kept." -f $_.Name) 'WARN' }
    }
    Get-ChildItem -Path $KitRoot -Filter ($Settings.AssetName + '.rolledback-*') -ErrorAction SilentlyContinue | ForEach-Object {
        try { Remove-Item $_.FullName -Force } catch {}
    }
    Remove-Item -Recurse -Force (Join-Path $KitRoot 'download') -ErrorAction SilentlyContinue

    # refresh the installed skills to the new version's text
    if ($Settings.Skills.Count -gt 0) {
        $failed = @(Install-Skills -Names @($Settings.Skills))
        if ($failed.Count -eq 0) { Write-Log ("Skills refreshed in {0}: {1}" -f $ClaudeSkillDir, ($Settings.Skills -join ', ')) 'OK' }
        else { Write-Log ("Skill refresh FAILED: {0}" -f ($failed -join ', ')) 'ERROR' }
    }
    Write-Log 'Restart Claude Code sessions to use the new version (running sessions keep the old one).' 'INFO'
    exit 0
}
catch {
    Write-Log $_.Exception.Message 'ERROR'
    exit 1
}
