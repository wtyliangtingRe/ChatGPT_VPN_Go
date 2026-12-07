@echo off
setlocal
cd /d "%USERPROFILE%" 2>nul || cd /d "%SystemRoot%" || exit /b 1
if not exist "%~dp0Troubleshoot.ps1" (
  echo Please extract the entire repository ZIP first.
  pause
  exit /b 1
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Troubleshoot.ps1"
set "rc=%ERRORLEVEL%"
echo.
if not "%rc%"=="0" echo The tool exited with code %rc%. See the message above.
pause
exit /b %rc%
