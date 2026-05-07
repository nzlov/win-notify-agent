# Windows notification source

The Linux host receiver in this directory is written in Go. The Windows client is PowerShell so it can be deployed without compiling a Windows binary.

The real Windows toast notification source has one platform constraint: Microsoft exposes notification history through the WinRT `UserNotificationListener` API. Access requires user approval, and Microsoft documents the `userNotificationListener` capability for packaged applications that use this API.

Practical options:

- Use `windows/win-notify-client.ps1 -Test` or `-Stdin` to verify the HTTP transport path.
- Use `windows/win-notify-client.ps1 -RequestAccess` interactively to request notification listener access, then run the same script without `-RequestAccess` to poll and forward toast notifications.
- Use taskbar flash forwarding for applications that call the Windows shell attention path instead of creating toast notifications. The client uses `RegisterShellHookWindow` and forwards `HSHELL_FLASH` events, which only indicate that a taskbar button requested attention. Flash events from sources already seen through toast forwarding are suppressed, and taskbar flash forwarding is rate-limited to one event per process every five minutes.
- If a Windows installation refuses WinRT listener access for an unpackaged PowerShell host, wrap the listener in a small packaged helper with the `userNotificationListener` capability and keep the same HTTP event format.

The event JSON sent to the Linux server is:

```json
{
  "id": "optional stable notification id",
  "app": "Application name",
  "title": "Notification title",
  "body": "Notification body",
  "timestamp": "2026-05-07T15:35:19+08:00"
}
```

Microsoft documentation:

- `UserNotificationListener`: https://learn.microsoft.com/en-us/windows/apps/design/shell/tiles-and-notifications/notification-listener
- `UserNotification`: https://learn.microsoft.com/en-us/uwp/api/windows.ui.notifications.usernotification
- `RegisterShellHookWindow`: https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-registershellhookwindow
