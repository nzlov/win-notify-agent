#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$Server = "http://192.168.122.1:17371/notify",
    [string]$Token = "",
    [string]$TokenFile = "",
    [string]$AppName = "Windows VM",
    [int]$PollSeconds = 2,
    [string]$LogFile = "",
    [switch]$RequestAccess,
    [switch]$IncludeExisting,
    [switch]$Once,
    [switch]$Stdin,
    [switch]$Test
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = "Stop"

function Get-AgentToken {
    if ($Token -ne "") {
        return $Token
    }
    if ($TokenFile -ne "" -and (Test-Path -LiteralPath $TokenFile)) {
        return (Get-Content -LiteralPath $TokenFile -Raw).Trim()
    }
    return ""
}

$script:AuthToken = Get-AgentToken

function Write-AgentLog {
    param([string]$Message)

    if ($LogFile -eq "") {
        return
    }

    $parent = Split-Path -Parent $LogFile
    if ($parent -ne "" -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }

    $timestamp = (Get-Date).ToString("o")
    Add-Content -LiteralPath $LogFile -Value "[$timestamp] $Message"
}

function Send-HostNotification {
    param(
        [string]$Id = "",
        [string]$App = $AppName,
        [string]$Title = "",
        [string]$Body = ""
    )

    if ($Title.Trim() -eq "" -and $Body.Trim() -eq "") {
        return
    }

    $event = [ordered]@{
        app = $App
        title = $Title
        body = $Body
        timestamp = (Get-Date).ToUniversalTime().ToString("o")
    }
    if ($Id -ne "") {
        $event.id = $Id
    }

    $headers = @{}
    if ($script:AuthToken -ne "") {
        $headers["Authorization"] = "Bearer $script:AuthToken"
    }

    $json = $event | ConvertTo-Json -Depth 4 -Compress
    $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    Invoke-RestMethod -Method Post -Uri $Server -ContentType "application/json; charset=utf-8" -Headers $headers -Body $bodyBytes | Out-Null
    Write-AgentLog "sent app='$App' title='$Title'"
}

function Wait-WinRtOperation {
    param(
        [Parameter(Mandatory = $true)][object]$Operation,
        [Parameter(Mandatory = $true)][type]$ResultType
    )

    Add-Type -AssemblyName System.Runtime.WindowsRuntime

    $asTask = @([System.WindowsRuntimeSystemExtensions].GetMethods() |
        Where-Object {
            $_.Name -eq "AsTask" -and
            $_.IsGenericMethodDefinition -and
            $_.GetParameters().Count -eq 1 -and
            $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
        })[0]
    if ($null -eq $asTask) {
        throw "Unable to find WinRT AsTask helper."
    }

    $task = $asTask.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
    if ($null -eq $task) {
        throw "Unable to convert WinRT async operation to Task."
    }

    return $task.GetAwaiter().GetResult()
}

function Initialize-NotificationListener {
    [void][Windows.UI.Notifications.Management.UserNotificationListener, Windows.UI.Notifications, ContentType = WindowsRuntime]
    [void][Windows.UI.Notifications.Management.UserNotificationListenerAccessStatus, Windows.UI.Notifications, ContentType = WindowsRuntime]
    [void][Windows.UI.Notifications.NotificationKinds, Windows.UI.Notifications, ContentType = WindowsRuntime]
    [void][Windows.UI.Notifications.UserNotification, Windows.UI.Notifications, ContentType = WindowsRuntime]

    $listener = [Windows.UI.Notifications.Management.UserNotificationListener]::Current
    if ($RequestAccess) {
        $operation = $listener.RequestAccessAsync()
        $requested = Wait-WinRtOperation -Operation $operation -ResultType ([Windows.UI.Notifications.Management.UserNotificationListenerAccessStatus])
        Write-Host "Notification listener access: $requested"
        Write-AgentLog "requested notification access: $requested"
    }

    $status = $listener.GetAccessStatus()
    Write-AgentLog "notification listener access status: $status"
    if ($status -ne [Windows.UI.Notifications.Management.UserNotificationListenerAccessStatus]::Allowed) {
        throw "Notification listener access is $status. Run this script interactively once with -RequestAccess, then approve access in Windows."
    }

    return $listener
}

function Get-ToastNotifications {
    param([Parameter(Mandatory = $true)][object]$Listener)

    $operation = $Listener.GetNotificationsAsync([Windows.UI.Notifications.NotificationKinds]::Toast)
    $notificationListType = [System.Collections.Generic.IReadOnlyList[Windows.UI.Notifications.UserNotification]]
    return @(Wait-WinRtOperation -Operation $operation -ResultType $notificationListType)
}

function Convert-ToastNotification {
    param([Parameter(Mandatory = $true)][object]$Notification)

    $app = ""
    try {
        $app = $Notification.AppInfo.DisplayInfo.DisplayName
    } catch {
        $app = ""
    }
    if ($app.Trim() -eq "") {
        try {
            $app = $Notification.AppInfo.AppUserModelId
        } catch {
            $app = $AppName
        }
    }

    $lines = @()
    try {
        foreach ($binding in @($Notification.Notification.Visual.Bindings)) {
            foreach ($textElement in @($binding.GetTextElements())) {
                $text = $textElement.Text.Trim()
                if ($text -ne "") {
                    $lines += $text
                }
            }
        }
    } catch {
        Write-AgentLog "failed to read notification text elements: $($_.Exception.Message)"
        $lines = @()
    }

    $title = $app
    $body = ""
    if ($lines.Count -gt 0) {
        $title = $lines[0]
    }
    if ($lines.Count -gt 1) {
        $body = ($lines[1..($lines.Count - 1)] -join "`n")
    }

    $id = ""
    try {
        $id = "$($Notification.AppInfo.AppUserModelId):$($Notification.Id)"
    } catch {
        $id = [guid]::NewGuid().ToString()
    }

    return [pscustomobject]@{
        Id = $id
        App = $app
        Title = $title
        Body = $body
    }
}

try {
    Write-AgentLog "client starting server='$Server' app='$AppName' test='$Test' stdin='$Stdin' once='$Once'"

    if ($Test) {
        Send-HostNotification -App $AppName -Title "Test" -Body "Hello from Windows PowerShell"
        exit 0
    }

    if ($Stdin) {
        while ($null -ne ($line = [Console]::In.ReadLine())) {
            $line = $line.Trim()
            if ($line -ne "") {
                Send-HostNotification -App $AppName -Title $AppName -Body $line
            }
        }
        exit 0
    }

    $listener = Initialize-NotificationListener
    $seen = @{}

    if (-not $IncludeExisting) {
        $existing = @(Get-ToastNotifications -Listener $listener)
        Write-AgentLog "initial notification count ignored: $($existing.Count)"
        foreach ($notification in $existing) {
            $event = Convert-ToastNotification -Notification $notification
            $seen[$event.Id] = $true
        }
    }

    do {
        foreach ($notification in Get-ToastNotifications -Listener $listener) {
            $event = Convert-ToastNotification -Notification $notification
            if (-not $seen.ContainsKey($event.Id)) {
                $seen[$event.Id] = $true
                Write-AgentLog "forwarding id='$($event.Id)' app='$($event.App)' title='$($event.Title)'"
                Send-HostNotification -Id $event.Id -App $event.App -Title $event.Title -Body $event.Body
            }
        }

        if ($Once) {
            break
        }
        Start-Sleep -Seconds $PollSeconds
    } while ($true)
} catch {
    Write-AgentLog "fatal: $($_.Exception.Message)"
    throw
}
