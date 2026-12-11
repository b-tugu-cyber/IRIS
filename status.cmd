@echo off
rem iris-agentic-dev kit: health check (changes nothing)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\status.ps1" %*
echo.
pause
