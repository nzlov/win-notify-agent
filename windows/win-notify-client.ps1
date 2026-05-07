#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$Server = "http://192.168.122.1:17371/notify",
    [string]$Token = "",
    [string]$TokenFile = "",
    [string]$AppName = "Windows VM",
    [int]$PollSeconds = 2,
    [string]$LogFile = "",
    [switch]$NoTaskbarFlash,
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

function Add-ToastCapableSource {
    param([Parameter(Mandatory = $true)][object]$Event)

    foreach ($value in @($Event.App, $Event.AppUserModelId)) {
        $key = ([string]$value).Trim().ToLowerInvariant()
        if ($key -ne "") {
            $script:ToastCapableSources[$key] = $true
        }
    }
}

function Test-ToastCapableFlashSource {
    param(
        [string]$ProcessName = "",
        [string]$WindowTitle = ""
    )

    $processKey = $ProcessName.Trim().ToLowerInvariant()
    $titleKey = $WindowTitle.Trim().ToLowerInvariant()
    foreach ($source in $script:ToastCapableSources.Keys) {
        if ($source -eq "") {
            continue
        }
        if ($processKey -ne "" -and ($source -like "*$processKey*" -or $processKey -like "*$source*")) {
            return $true
        }
        if ($titleKey -ne "" -and $titleKey.Contains($source)) {
            return $true
        }
    }

    return $false
}

function Initialize-TaskbarFlashListener {
    if ("WinNotifyAgent.TaskbarFlashListener" -as [type]) {
        return
    }

    Add-Type -ReferencedAssemblies "System.Windows.Forms", "System.Drawing" -TypeDefinition @"
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace WinNotifyAgent
{
    public sealed class TaskbarFlashEvent
    {
        public IntPtr WindowHandle { get; set; }
        public int ProcessId { get; set; }
        public string ProcessName { get; set; }
        public string WindowTitle { get; set; }
        public string Kind { get; set; }
        public DateTime Timestamp { get; set; }
    }

    public static class TaskbarFlashListener
    {
        private const int HSHELL_FLASH = 0x8006;
        private const int HSHELL_REDRAW = 6;
        private static readonly ConcurrentQueue<TaskbarFlashEvent> Events = new ConcurrentQueue<TaskbarFlashEvent>();
        private static readonly ConcurrentQueue<string> Errors = new ConcurrentQueue<string>();
        private static readonly ConcurrentQueue<string> Statuses = new ConcurrentQueue<string>();
        private static readonly object StartLock = new object();
        private static Thread thread;
        private static int shellHookMessage;

        public static void Start()
        {
            lock (StartLock)
            {
                if (thread != null)
                {
                    return;
                }

                thread = new Thread(RunMessageLoop);
                thread.IsBackground = true;
                thread.SetApartmentState(ApartmentState.STA);
                thread.Start();
            }
        }

        public static TaskbarFlashEvent[] DrainEvents()
        {
            var result = new List<TaskbarFlashEvent>();
            TaskbarFlashEvent item;
            while (Events.TryDequeue(out item))
            {
                result.Add(item);
            }
            return result.ToArray();
        }

        public static string[] DrainErrors()
        {
            var result = new List<string>();
            string item;
            while (Errors.TryDequeue(out item))
            {
                result.Add(item);
            }
            return result.ToArray();
        }

        public static string[] DrainStatuses()
        {
            var result = new List<string>();
            string item;
            while (Statuses.TryDequeue(out item))
            {
                result.Add(item);
            }
            return result.ToArray();
        }

        private static void RunMessageLoop()
        {
            try
            {
                shellHookMessage = RegisterWindowMessage("SHELLHOOK");
                using (var window = new ShellHookWindow())
                {
                    var handle = window.Handle;
                    if (!RegisterShellHookWindow(handle))
                    {
                        Errors.Enqueue("RegisterShellHookWindow failed.");
                        return;
                    }
                    Statuses.Enqueue("RegisterShellHookWindow succeeded.");
                    Application.Run(window);
                    DeregisterShellHookWindow(handle);
                }
            }
            catch (Exception ex)
            {
                Errors.Enqueue(ex.Message);
            }
        }

        private static void AddFlashEvent(IntPtr hwnd, string kind)
        {
            int pid;
            GetWindowThreadProcessId(hwnd, out pid);

            string processName = "";
            if (pid > 0)
            {
                try
                {
                    processName = Process.GetProcessById(pid).ProcessName;
                }
                catch
                {
                    processName = "";
                }
            }

            var title = new StringBuilder(512);
            GetWindowText(hwnd, title, title.Capacity);

            Events.Enqueue(new TaskbarFlashEvent
            {
                WindowHandle = hwnd,
                ProcessId = pid,
                ProcessName = processName,
                WindowTitle = title.ToString(),
                Kind = kind,
                Timestamp = DateTime.UtcNow
            });
        }

        private sealed class ShellHookWindow : Form
        {
            protected override void SetVisibleCore(bool value)
            {
                base.SetVisibleCore(false);
            }

            protected override void WndProc(ref Message m)
            {
                if (m.Msg == shellHookMessage && m.WParam.ToInt32() == HSHELL_FLASH)
                {
                    AddFlashEvent(m.LParam, "flash");
                }
                else if (m.Msg == shellHookMessage && m.WParam.ToInt32() == HSHELL_REDRAW)
                {
                    AddFlashEvent(m.LParam, "redraw");
                }
                base.WndProc(ref m);
            }
        }

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool RegisterShellHookWindow(IntPtr hwnd);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool DeregisterShellHookWindow(IntPtr hwnd);

        [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
        private static extern int RegisterWindowMessage(string lpString);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out int lpdwProcessId);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    }
}
"@
}

function Start-TaskbarFlashListener {
    if ($NoTaskbarFlash -or $Once) {
        return
    }

    try {
        Initialize-TaskbarFlashListener
        [WinNotifyAgent.TaskbarFlashListener]::Start()
        Write-AgentLog "taskbar flash listener started"
    } catch {
        Write-AgentLog "failed to start taskbar flash listener: $($_.Exception.Message)"
    }
}

function Receive-TaskbarFlashNotifications {
    if ($NoTaskbarFlash -or $Once -or -not ("WinNotifyAgent.TaskbarFlashListener" -as [type])) {
        return
    }

    foreach ($errorMessage in [WinNotifyAgent.TaskbarFlashListener]::DrainErrors()) {
        Write-AgentLog "taskbar flash listener error: $errorMessage"
    }
    foreach ($statusMessage in [WinNotifyAgent.TaskbarFlashListener]::DrainStatuses()) {
        Write-AgentLog "taskbar flash listener status: $statusMessage"
    }

    foreach ($flash in [WinNotifyAgent.TaskbarFlashListener]::DrainEvents()) {
        $processName = [string]$flash.ProcessName
        $windowTitle = [string]$flash.WindowTitle
        $kind = [string]$flash.Kind
        $cooldownKey = $processName.Trim().ToLowerInvariant()
        if ($cooldownKey -eq "") {
            $cooldownKey = "pid:$($flash.ProcessId)"
        }

        if (Test-ToastCapableFlashSource -ProcessName $processName -WindowTitle $windowTitle) {
            Write-AgentLog "suppressed taskbar flash for toast-capable source process='$processName' title='$windowTitle'"
            continue
        }

        $now = Get-Date
        if ($script:TaskbarFlashLastSent.ContainsKey($cooldownKey)) {
            $elapsed = $now - $script:TaskbarFlashLastSent[$cooldownKey]
            if ($elapsed.TotalMinutes -lt 5) {
                Write-AgentLog "suppressed taskbar flash cooldown process='$processName' title='$windowTitle'"
                continue
            }
        }

        $title = $windowTitle
        if ($title.Trim() -eq "") {
            $title = $processName
        }
        if ($title.Trim() -eq "") {
            $title = "Windows taskbar alert"
        }

        $body = [string]::Concat([char]0x6709, [char]0x65B0, [char]0x6D88, [char]0x606F)

        $id = "taskbar-flash:$($flash.ProcessId):$($flash.Timestamp.ToFileTimeUtc())"
        $script:TaskbarFlashLastSent[$cooldownKey] = $now
        Write-AgentLog "forwarding taskbar flash kind='$kind' process='$processName' title='$title' body='$body'"
        Send-HostNotification -Id $id -App $AppName -Title $title -Body $body
    }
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
    $appUserModelId = ""
    try {
        $appUserModelId = [string]$Notification.AppInfo.AppUserModelId
        $id = "$($appUserModelId):$($Notification.Id)"
    } catch {
        $id = [guid]::NewGuid().ToString()
    }

    return [pscustomobject]@{
        Id = $id
        App = $app
        AppUserModelId = $appUserModelId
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
    Start-TaskbarFlashListener
    $seen = @{}
    $script:ToastCapableSources = @{}
    $script:TaskbarFlashLastSent = @{}

    if (-not $IncludeExisting) {
        $existing = @(Get-ToastNotifications -Listener $listener)
        Write-AgentLog "initial notification count ignored: $($existing.Count)"
        foreach ($notification in $existing) {
            $event = Convert-ToastNotification -Notification $notification
            Add-ToastCapableSource -Event $event
            $seen[$event.Id] = $true
        }
    }

    do {
        Receive-TaskbarFlashNotifications

        foreach ($notification in Get-ToastNotifications -Listener $listener) {
            $event = Convert-ToastNotification -Notification $notification
            Add-ToastCapableSource -Event $event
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
