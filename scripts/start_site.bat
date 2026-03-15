@echo off
REM ============================================================
REM  NBA Always-On Site — Background Launcher
REM ============================================================
REM  Starts the always-on site as a background process.
REM  No terminal window required after launch.
REM
REM  Usage:
REM    scripts\start_site.bat
REM    scripts\start_site.bat 8080
REM    scripts\start_site.bat 8080 0.0.0.0
REM ============================================================

set PORT=%1
if "%PORT%"=="" set PORT=8080
set HOST=%2
if "%HOST%"=="" set HOST=127.0.0.1

cd /d "%~dp0\.."

if not exist "output" mkdir output

echo Starting NBA Always-On Site on http://%HOST%:%PORT% ...
start /b "" Rscript scripts/run_always_on_site.R --host=%HOST% --port=%PORT% > output/site.log 2>&1

echo.
echo   Site started in background.
echo   Log:  output\site.log
echo   URL:  http://%HOST%:%PORT%
echo.
echo   To stop: scripts\stop_site.bat
echo.
