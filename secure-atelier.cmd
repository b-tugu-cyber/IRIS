@echo off
rem iris-agentic-dev kit: make IRIS require a password on /api/atelier (log in as your user, not UnknownUser)
rem   safe: changes nothing unless VS Code Server Manager has your password; restores the old setting if the login check fails
if exist "%~dp0.git" (
  echo Updating the kit: git pull ...
  git -C "%~dp0." pull --ff-only
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\secure-atelier.ps1" %*
echo.
pause
