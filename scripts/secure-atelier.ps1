<#
.SYNOPSIS
  Makes IRIS require a password on /api/atelier, so the kit (and VS Code) log in as your own user
  instead of UnknownUser. Safe: it changes nothing unless VS Code Server Manager already has your
  password, and it puts the old setting back if the login check fails afterwards.

.DESCRIPTION
  1. Checks iad can read your password from VS Code Server Manager (otherwise VS Code would lose access).
  2. Finds the IRIS installation that serves Server.Port, and sets /api/atelier to "Password" only
     (AutheEnabled = 32) through the IRIS terminal in %SYS.
  3. Logs in through iad. If that fails, restores the previous setting.

.PARAMETER DryRun      Only show what would be done.
.PARAMETER InstallDir  IRIS installation folder, when it is not under C:\InterSystems.
#>
param([switch]$DryRun, [string]$InstallDir = '', [switch]$SkipLoginCheck)
. (Join-Path $PSScriptRoot 'common.ps1')
$s = $Settings.Server

function Invoke-IrisTerminal([string]$Dir, [string]$Code) {
    $in = [IO.Path]::GetTempFileName()
    Set-Content -Path $in -Encoding ASCII -Value @($Code, 'Halt')
    $out = cmd /c ('"' + (Join-Path $Dir 'bin\irisdb.exe') + '" -s"' + (Join-Path $Dir 'mgr') + '" -U%SYS < "' + $in + '" 2>&1') | Out-String
    Remove-Item $in -Force
    return $out
}

try {
    Write-Log '=== secure /api/atelier ==='

    # 0. is it needed? ---------------------------------------------------------------
    $user = Test-IadConnection
    if (-not $SkipLoginCheck -and $user -and $user -ne 'UnknownUser') { Write-Log ("Already logging in as {0}: nothing to do." -f $user) 'OK'; exit 0 }

    # 1. password available from Server Manager? --------------------------------------
    $cred = Invoke-IadText ('check-sm-credential "' + $s.Name + '" "' + $s.Username + '"')
    if ($cred -notmatch 'OK: resolved') {
        Write-Log ("VS Code Server Manager has no saved password for {0} on '{1}'. Nothing changed." -f $s.Username, $s.Name) 'ERROR'
        Write-Log "In VS Code: InterSystems Server Manager > right-click the server > Reconnect (or Set password), then run this again." 'ERROR'
        exit 1
    }
    Write-Log ("Password for {0} found in VS Code Server Manager" -f $s.Username) 'OK'

    # 2. find the IRIS installation that serves this port --------------------------------
    if (-not $InstallDir) {
        foreach ($d in (Get-ChildItem 'C:\InterSystems' -Directory -ErrorAction SilentlyContinue)) {
            $cpf = Join-Path $d.FullName 'iris.cpf'
            if ((Test-Path $cpf) -and (Test-Path (Join-Path $d.FullName 'bin\irisdb.exe')) -and (Select-String -Path $cpf -Pattern ('^WebServerPort=' + $s.Port + '$') -Quiet)) { $InstallDir = $d.FullName; break }
        }
    }
    if (-not $InstallDir) { throw ("No IRIS installation with WebServerPort={0} under C:\InterSystems. Run with -InstallDir <folder>, or use the Management Portal (docs/KNOWN-ISSUES.md #7)." -f $s.Port) }
    Write-Log ("IRIS installation: {0}" -f $InstallDir)

    $get = 'Do ##class(Security.Applications).Get("/api/atelier",.p) Write !,"AUTHE=",$Get(p("AutheEnabled")),!'
    $out = Invoke-IrisTerminal $InstallDir $get
    if ($out -notmatch 'AUTHE=(\d+)') {
        throw ("Could not read the setting through the IRIS terminal (it may ask for a login). Use the Management Portal instead: docs/KNOWN-ISSUES.md #7. Output: " + ($out.Trim() -split "`r?`n" | Select-Object -Last 2) -join ' ')
    }
    $before = $Matches[1]
    Write-Log ("/api/atelier AutheEnabled is {0} (64 = no password, 32 = password only)" -f $before)
    if ($before -eq '32') { Write-Log 'Already password only. If you still log in as UnknownUser, check IRIS security settings.' 'WARN'; exit 0 }
    if ($DryRun) { Write-Log 'Dry run: would set AutheEnabled to 32.' 'OK'; exit 0 }

    # 3. change, verify, roll back on failure ------------------------------------------
    $set = 'Kill q Set q("AutheEnabled")=32 Set sc=##class(Security.Applications).Modify("/api/atelier",.q) Write !,"SET=",$Select(sc=1:"OK",1:$System.Status.GetErrorText(sc)),!'
    $out = Invoke-IrisTerminal $InstallDir $set
    if ($out -notmatch 'SET=OK') { throw ("IRIS refused the change: " + (($out -split "`r?`n" | Select-String 'SET=') -join ' ')) }
    Write-Log '/api/atelier set to password only' 'OK'

    Start-Sleep -Seconds 2
    $user = Test-IadConnection
    if ($user -and $user -ne 'UnknownUser') {
        Write-Log ("Login check: logged in as {0}. Restart VS Code if it shows a connection error." -f $user) 'OK'
        exit 0
    }
    # the saved password did not work: put the old setting back so nothing stops working
    $undo = 'Kill q Set q("AutheEnabled")=' + $before + ' Set sc=##class(Security.Applications).Modify("/api/atelier",.q) Write !,"UNDO=",$Select(sc=1:"OK",1:$System.Status.GetErrorText(sc)),!'
    $null = Invoke-IrisTerminal $InstallDir $undo
    Write-Log ("Login failed with the saved password ({0}); the old setting ({1}) was restored. Fix the password in VS Code Server Manager and run this again." -f $script:IadLastError, $before) 'ERROR'
    exit 1
}
catch {
    Write-Log $_.Exception.Message 'ERROR'
    exit 1
}
