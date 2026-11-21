@echo off
rem Network Scanner - double-click to start it.
rem Each time, this makes (or refreshes) the Network Scanner shortcut in this folder and in the Start menu,
rem then starts Network Scanner from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Network Scanner without a console window.
rem The execution-policy bypass applies to Network Scanner's own run only; no Windows settings are changed.
rem If Network Scanner doesn't open, run   "Network Scanner.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Network-Scanner.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-NetworkScannerShortcut.ps1" -Launch
if errorlevel 1 pause
