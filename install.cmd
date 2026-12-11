@echo off
rem iris-agentic-dev kit: ONE-CLICK install for a new PC
rem   1) setup (auto-detects the IRIS server from VS Code Server Manager)
rem   2) weekly auto-update ON (binary + skills + this kit via git pull)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\setup.ps1" && powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\auto-update.ps1" && powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\status.ps1"
echo.
pause
