@echo off
setlocal EnableExtensions
title FuelPoint Kiosk Setup
set "KIOSK_BAT=%~f0"

echo.
echo FuelPoint kiosk setup
echo This changes only the Windows account you are signed in as.
echo Sign in as the station account before using this file.
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$raw = Get-Content -LiteralPath $env:KIOSK_BAT -Raw; $mark = '###PS1###'; $i = $raw.LastIndexOf($mark); if ($i -lt 0) { Write-Host 'Setup file is damaged.'; exit 1 }; $code = $raw.Substring($i + $mark.Length).TrimStart([char]13, [char]10); Invoke-Expression $code"
echo.
pause
exit /b %ERRORLEVEL%
###PS1###
$ErrorActionPreference = 'Stop'

if (-not [Environment]::Is64BitProcess) {
  Write-Host 'Use the normal Windows PowerShell, not the x86 shortcut.'
  exit 1
}

$package = Get-AppxPackage -Name 'com.fuelpoint.stationos' | Select-Object -First 1
if ($null -eq $package) {
  Write-Host 'FuelPoint is not installed for this Windows account.'
  Write-Host 'Install FuelPoint while signed in as this account, then double-click this file again.'
  exit 1
}

$dir = 'C:\FuelPoint'
try {
  New-Item -Path $dir -ItemType Directory -Force | Out-Null
} catch {
  Write-Host "Could not create $dir."
  Write-Host $_.Exception.Message
  exit 1
}

$kioskPs1 = @'
$ErrorActionPreference = "Continue"
$log = "C:\FuelPoint\kiosk.log"
function Write-Log($message) {
  "$(Get-Date -Format o) $message" | Add-Content -Path $log
}
Add-Type -TypeDefinition @"
using System;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
namespace FuelPointKiosk {
  public enum ActivateOptions { None = 0 }
  [ComImport, Guid("2e941141-7f97-4756-ba1d-9decde894a3d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  public interface IApplicationActivationManager {
    IntPtr ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId, [MarshalAs(UnmanagedType.LPWStr)] string arguments, ActivateOptions options, out uint processId);
    IntPtr ActivateForFile([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId, IntPtr itemArray, [MarshalAs(UnmanagedType.LPWStr)] string verb, out uint processId);
    IntPtr ActivateForProtocol([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId, IntPtr itemArray, out uint processId);
  }
  [ComImport, Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")]
  public class ApplicationActivationManager : IApplicationActivationManager {
    [MethodImpl(MethodImplOptions.InternalCall, MethodCodeType = MethodCodeType.Runtime)]
    public extern IntPtr ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId, [MarshalAs(UnmanagedType.LPWStr)] string arguments, ActivateOptions options, out uint processId);
    [MethodImpl(MethodImplOptions.InternalCall, MethodCodeType = MethodCodeType.Runtime)]
    public extern IntPtr ActivateForFile([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId, IntPtr itemArray, [MarshalAs(UnmanagedType.LPWStr)] string verb, out uint processId);
    [MethodImpl(MethodImplOptions.InternalCall, MethodCodeType = MethodCodeType.Runtime)]
    public extern IntPtr ActivateForProtocol([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId, IntPtr itemArray, out uint processId);
  }
}
"@
$activator = New-Object FuelPointKiosk.ApplicationActivationManager
Write-Log "Kiosk shell started"
while ($true) {
  try {
    $pkg = Get-AppxPackage -Name "com.fuelpoint.stationos" | Select-Object -First 1
    if ($null -eq $pkg) {
      Write-Log "FuelPoint package not visible yet"
    } else {
      $running = Get-Process -Name "fuel_dispenser" -ErrorAction SilentlyContinue
      if (-not $running) {
        $appId = "$($pkg.PackageFamilyName)!fueldispenser"
        $processId = [uint32]0
        $hr = $activator.ActivateApplication($appId, "", [FuelPointKiosk.ActivateOptions]::None, [ref]$processId)
        Write-Log "Launch result $hr process $processId"
      }
    }
  } catch {
    Write-Log $_.Exception.Message
  }
  Start-Sleep -Seconds 5
}
'@
[System.IO.File]::WriteAllText((Join-Path $dir 'kiosk.ps1'), $kioskPs1.Trim() + "`r`n", (New-Object System.Text.UTF8Encoding $true))

$kioskVbs = "Set shell = CreateObject(""Wscript.Shell"")`r`nshell.Run ""powershell.exe -Sta -NoProfile -ExecutionPolicy Bypass -File C:\FuelPoint\kiosk.ps1"", 0, True`r`n"
[System.IO.File]::WriteAllText((Join-Path $dir 'kiosk.vbs'), $kioskVbs, [System.Text.Encoding]::ASCII)

$command = 'C:\Windows\System32\wscript.exe //B //Nologo C:\FuelPoint\kiosk.vbs'
$winlogon = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Winlogon'
if (-not (Test-Path -LiteralPath $winlogon)) {
  New-Item -Path $winlogon -Force | Out-Null
}
New-ItemProperty -Path $winlogon -Name 'Shell' -Value $command -PropertyType String -Force | Out-Null
$saved = (Get-ItemProperty -LiteralPath $winlogon -Name 'Shell').Shell
if ($saved -ne $command) {
  Write-Host 'Windows did not keep the kiosk setting.'
  Write-Host "Current value: $saved"
  exit 1
}

Write-Host 'Kiosk is ready for this Windows account.'
Write-Host 'Sign out, then sign back in. FuelPoint opens with no desktop.'
Write-Host ''
Write-Host 'To turn kiosk off, double-click remove_kiosk.bat and sign out again.'
exit 0
