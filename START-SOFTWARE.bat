@echo off
setlocal
title OpenWA Local Service Starter

echo Starting OpenWA local services...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\openwa-service-manager.ps1" start
echo.
echo Local URLs:
echo   Core dashboard:  http://127.0.0.1:2886/
echo   Bulk workspace:  http://127.0.0.1:2886/bulk/
echo   API docs:        http://127.0.0.1:2785/api/docs
echo.
echo No Windows auto-start, browser auto-launch, or public tunnel is enabled.
pause
