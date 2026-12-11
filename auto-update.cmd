@echo off
rem iris-agentic-dev kit: turn weekly auto-update ON (add -Disable to turn it OFF)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\auto-update.ps1" %*
echo.
pause
