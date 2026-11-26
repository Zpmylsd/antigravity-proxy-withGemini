@echo off
setlocal
chcp 65001 >nul
title Gemini-Proxy Doctor

set "SCRIPT=%~dp0gemini-doctor.ps1"
if not exist "%SCRIPT%" (
    if exist "%~dp0scripts\gemini-doctor.ps1" (
        set "SCRIPT=%~dp0scripts\gemini-doctor.ps1"
    ) else (
        echo [ERROR] gemini-doctor.ps1 not found in this folder.
        echo         Keep gemini-doctor.bat and gemini-doctor.ps1 together.
        pause
        exit /b 3
    )
)

echo Running Gemini-Proxy doctor ...
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" %*
set "RC=%ERRORLEVEL%"

echo.
echo Exit code %RC%:  0 healthy / 1 needs repair / 2 repair incomplete / 3 environment or arguments
pause
endlocal
exit /b %RC%
