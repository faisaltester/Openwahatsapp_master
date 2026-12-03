@echo off
setlocal
title OpenWA Setup On New Computer

where node >nul 2>nul
if %errorlevel% neq 0 (
    echo Node.js v22 or later is required: https://nodejs.org/
    pause
    exit /b 1
)

if not exist "%~dp0node_modules\" (
    call npm install
)

echo Applying WhatsApp Web compatibility patches...
node "%~dp0scripts\patch-wwebjs-201832.js"
node "%~dp0scripts\patch-wwebjs-newsletter-preview.js"
node "%~dp0scripts\patch-wwebjs-status.js"
node "%~dp0scripts\patch-wwebjs-ready-sync.js"
node "%~dp0scripts\patch-wwebjs-participant-arity.js"
node "%~dp0scripts\patch-wwebjs-block.js"
node "%~dp0scripts\patch-wwebjs-group-description.js"

echo Setup complete. Windows auto-start is disabled; run START-SOFTWARE.bat manually.
pause
