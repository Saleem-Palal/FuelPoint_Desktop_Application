@echo off
setlocal EnableExtensions
title FuelPoint Kiosk Remove
echo.
echo This turns kiosk off for the Windows account you are signed in as.
echo.
reg delete "HKCU\Software\Microsoft\Windows NT\CurrentVersion\Winlogon" /v Shell /f
if errorlevel 1 (
  echo.
  echo Kiosk was not set for this account, or Windows refused the change.
) else (
  echo.
  echo Kiosk is off for this Windows account.
  echo Sign out, then sign back in. The normal desktop will return.
)
echo.
pause
exit /b 0
