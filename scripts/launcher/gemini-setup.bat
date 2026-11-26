@echo off
chcp 65001 >nul 2>&1
setlocal
title Gemini-Proxy Smart Setup Wizard

REM ============================================================================
REM Gemini-Proxy Smart Setup & Management Wizard (Google Gemini Desktop)
REM Supported: Chinese / English / Russian
REM Auto-detect: Google Gemini Desktop for Windows (Gemini.exe)
REM ============================================================================

set "CUR_DIR=%~dp0"
if exist "%CUR_DIR%launcher\install-gemini-windows.ps1" (
    set "PS_SCRIPT=%CUR_DIR%launcher\install-gemini-windows.ps1"
) else if exist "%CUR_DIR%scripts\launcher\install-gemini-windows.ps1" (
    set "PS_SCRIPT=%CUR_DIR%scripts\launcher\install-gemini-windows.ps1"
) else if exist "%CUR_DIR%install-gemini-windows.ps1" (
    set "PS_SCRIPT=%CUR_DIR%install-gemini-windows.ps1"
) else (
    echo [Error] Gemini installation script ^(install-gemini-windows.ps1^) not found.
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" %*
if %ERRORLEVEL% neq 0 (
    echo.
    echo [Notice] Execution exited.
)
endlocal
