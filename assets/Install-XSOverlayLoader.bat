@echo off
setlocal
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0Install-XSOverlayLoader.ps1" %*
set "result=%errorlevel%"
if "%result%"=="2" exit /b 0
pause
if not "%result%"=="0" exit /b %result%
for %%I in ("%~dp0.BepInEx-XSOverlay-Payload") do (
    set "payloadPath=%%~fI"
    set "payloadAttributes=%%~aI"
)
if /i not "%payloadPath%"=="%~dp0.BepInEx-XSOverlay-Payload" exit /b 1
if not "%payloadAttributes:l=%"=="%payloadAttributes%" exit /b 1
if exist "%payloadPath%\" rmdir /s /q "%payloadPath%"
if exist "%payloadPath%" exit /b 1
rem End the batch context before deleting the installer.
(goto) 2>nul & del /q "%~dp0Install-XSOverlayLoader.ps1" "%~f0"
