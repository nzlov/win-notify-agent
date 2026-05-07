#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$TaskName = "WinNotifyAgent",
    [string]$InstallDir = "$env:LOCALAPPDATA\WinNotifyAgent",
    [switch]$KeepFiles
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = "Stop"

if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Host "Removed scheduled task '$TaskName'."
}

if (-not $KeepFiles -and (Test-Path -LiteralPath $InstallDir)) {
    Remove-Item -LiteralPath $InstallDir -Recurse -Force
    Write-Host "Removed $InstallDir."
}
