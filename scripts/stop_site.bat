@echo off
REM ============================================================
REM  NBA Always-On Site — Stop Background Process
REM  Sprint 17: Graceful shutdown via /shutdown endpoint first,
REM  then fallback to forceful taskkill after 5 seconds.
REM ============================================================

echo Stopping NBA Always-On Site...

REM Try graceful shutdown first
echo   Requesting graceful shutdown...
curl -s http://127.0.0.1:8080/shutdown >nul 2>&1
if %errorlevel% equ 0 (
  echo   Waiting 5 seconds for graceful exit...
  timeout /t 5 /nobreak >nul
)

REM Forceful kill of any remaining Rscript processes
for /f "tokens=2 delims=," %%i in ('tasklist /fi "imagename eq Rscript.exe" /fo csv /nh 2^>nul') do (
  echo   Stopping PID %%~i
  taskkill /pid %%~i /f >nul 2>&1
)
echo Done.
