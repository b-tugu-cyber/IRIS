@echo off
rem iris-agentic-dev kit: setup
rem get the latest kit scripts first (when this folder is a git clone)
if exist "%~dp0.git" (
  echo Updating the kit: git pull ...
  git -C "%~dp0." pull --ff-only
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\setup.ps1" %*
echo.
pause
