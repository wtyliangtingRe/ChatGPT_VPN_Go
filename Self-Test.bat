@echo off
setlocal
cd /d "%USERPROFILE%"
if not exist "%~dp0Troubleshoot.ps1" (
  echo Please extract the entire repository ZIP first.
  pause
  exit /b 1
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Troubleshoot.ps1" -SelfTest
set "rc=%ERRORLEVEL%"
echo.
if not "%rc%"=="0" echo Self-test failed. See the message above.
pause
exit /b %rc%
