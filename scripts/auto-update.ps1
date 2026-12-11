<#
.SYNOPSIS
  Turns weekly automatic updates on or off (a Windows Task Scheduler task for the current user; no admin needed).

.PARAMETER Disable  Remove the scheduled task.
.PARAMETER Day      Day of week (default Monday).
.PARAMETER Time     Time of day (default 09:00).
#>
param([switch]$Disable, [string]$Day = 'Monday', [string]$Time = '09:00')
. (Join-Path $PSScriptRoot 'common.ps1')

$taskName = 'iris-agentic-dev auto-update'
try {
    if ($Disable) {
        if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
            Write-Log "Auto-update disabled (task '$taskName' removed)." 'OK'
        } else {
            Write-Log 'Auto-update was not enabled.' 'OK'
        }
        exit 0
    }

    $update = Join-Path $PSScriptRoot 'update.ps1'
    $action  = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $update + '"')
    $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $Day -At $Time
    $opts    = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
    $user    = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $princ   = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $opts -Principal $princ `
        -Description 'Updates iris-agentic-dev (checksum-verified, waits MinReleaseAgeDays, keeps a backup). Log: logs folder of the kit.' -Force | Out-Null
    Write-Log ("Auto-update enabled: every {0} {1} (runs at next logon if the PC was off)." -f $Day, $Time) 'OK'
    exit 0
}
catch {
    Write-Log $_.Exception.Message 'ERROR'
    exit 1
}
