@echo off
REM ============================================================
REM  NBA Always-On Site — Stop Background Process
REM ============================================================

echo Stopping NBA Always-On Site...
for /f "tokens=2 delims=," %%i in ('tasklist /fi "imagename eq Rscript.exe" /fo csv /nh 2^>nul') do (
  echo   Stopping PID %%~i
  taskkill /pid %%~i /f >nul 2>&1
)
echo Done.
