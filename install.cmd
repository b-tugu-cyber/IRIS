@echo off
rem iris-agentic-dev kit: install / upgrade / repair (safe to run again on a PC that already has it)
rem   install.cmd                 normal (repairs what is broken, updates, turns auto-update on)
rem   install.cmd -Reinstall      download again, rewrite configs (backups kept), reinstall skills
rem   install.cmd -NoAutoUpdate   do not turn auto-update on
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\install.ps1" %*
echo.
pause
