@echo off
setlocal DisableDelayedExpansion
rem  Starts WindowsGG with a double-click. A fresh Windows PC refuses every .ps1, so this gives
rem  Windows PowerShell the bypass for this one run and changes no setting. The script itself
rem  asks for administrator rights. This file does nothing else.
rem  winGG10-11.ps1 is the same script under the name it has on the releases page.
set "SCRIPT=%~dp0winGG10&11.ps1"
if not exist "%SCRIPT%" set "SCRIPT=%~dp0winGG10-11.ps1"
if not exist "%SCRIPT%" (
    echo.
    echo   The WindowsGG script is not next to this file, so nothing was started.
    echo.
    echo   If you opened this inside a ZIP: close it, right-click the ZIP, choose Extract All,
    echo   and start this file from the extracted folder.
    echo   Otherwise put winGG10^&11.ps1 or winGG10-11.ps1 in the same folder as this file.
    echo.
    pause
    exit /b 1
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%"
if %errorlevel% equ 0 exit /b 0
pause
exit /b 1
