#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$Server = "http://192.168.122.1:17371/notify",
    [Parameter(Mandatory = $true)][string]$Token,
    [string]$TaskName = "WinNotifyAgent",
    [string]$InstallDir = "$env:LOCALAPPDATA\WinNotifyAgent",
    [int]$PollSeconds = 2,
    [switch]$NoTaskbarFlash,
    [switch]$RequestAccessNow,
    [switch]$NoStartNow
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = "Stop"

$sourceClient = Join-Path $PSScriptRoot "win-notify-client.ps1"
if (-not (Test-Path -LiteralPath $sourceClient)) {
    throw "Missing client script: $sourceClient"
}

New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null

$targetClient = Join-Path $InstallDir "win-notify-client.ps1"
$tokenPath = Join-Path $InstallDir "token.txt"
$logPath = Join-Path $InstallDir "agent.log"
Copy-Item -LiteralPath $sourceClient -Destination $targetClient -Force
Set-Content -LiteralPath $tokenPath -Value $Token -NoNewline

$powershell = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
$arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Server "{1}" -TokenFile "{2}" -PollSeconds {3} -LogFile "{4}"' -f $targetClient, $Server, $tokenPath, $PollSeconds, $logPath
if ($NoTaskbarFlash) {
    $arguments = "$arguments -NoTaskbarFlash"
}

$action = New-ScheduledTaskAction -Execute $powershell -Argument $arguments
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited

if ($RequestAccessNow) {
    & $powershell -NoProfile -ExecutionPolicy Bypass -File $targetClient -Server $Server -TokenFile $tokenPath -LogFile $logPath -RequestAccess -Once
    if ($LASTEXITCODE -ne 0) {
        throw "Notification access request failed with exit code $LASTEXITCODE. Scheduled task registration was skipped."
    }
}

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Description "Forward Windows VM toast notifications to the Linux host." -Force | Out-Null

if (-not $NoStartNow) {
    Start-ScheduledTask -TaskName $TaskName
}

Write-Host "Installed scheduled task '$TaskName'."
Write-Host "Client script: $targetClient"
Write-Host "Token file: $tokenPath"
Write-Host "Log file: $logPath"
if (-not $NoStartNow) {
    Write-Host "Started scheduled task '$TaskName'."
}
