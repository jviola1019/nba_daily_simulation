@echo off
REM ============================================================
REM  NBA Always-On Site — Windows Task Scheduler Auto-Start
REM ============================================================
REM  Creates a scheduled task that starts the site on user logon.
REM  Run this script once with admin privileges.
REM
REM  To remove: schtasks /delete /tn "NBA_AlwaysOn" /f
REM ============================================================

set SCRIPT_DIR=%~dp0
set PROJECT_DIR=%SCRIPT_DIR%..

echo Creating scheduled task: NBA_AlwaysOn
schtasks /create ^
  /tn "NBA_AlwaysOn" ^
  /tr "cmd /c cd /d \"%PROJECT_DIR%\" && Rscript scripts/run_always_on_site.R --host=127.0.0.1 --port=8080 > output/site.log 2>&1" ^
  /sc onlogon ^
  /rl highest ^
  /f

if %errorlevel%==0 (
  echo.
  echo   Task created successfully.
  echo   The site will auto-start on next login.
  echo   Open http://127.0.0.1:8080 in your browser.
  echo.
  echo   To remove: schtasks /delete /tn "NBA_AlwaysOn" /f
) else (
  echo.
  echo   Failed. Try running as Administrator.
)
