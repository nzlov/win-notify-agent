# win-notify-agent

Forward Windows VM notification events to a Linux host notification daemon.

This is split into:

- `win-notify-server`: Linux host HTTP receiver that calls `notify-send`.
- `windows/win-notify-client.ps1`: Windows PowerShell client that forwards toast notifications, taskbar flash alerts, stdin lines, or test events.
- `windows/install-startup.ps1`: installs the PowerShell client as a per-user scheduled task at logon.

Microsoft exposes toast history through `UserNotificationListener`, which requires user authorization and may require Windows app capability/package identity depending on the Windows runtime context. See `docs/windows-notifications.md`.

## Build

From this directory:

```sh
go build ./...
```

Build the Linux server:

```sh
go build -o win-notify-server ./cmd/win-notify-server
```

Install the server binary somewhere stable, for example:

```sh
install -Dm755 win-notify-server ~/.local/bin/win-notify-server
```

## Run

On the Linux host:

```sh
./win-notify-server -listen 192.168.122.1:17371 -token change-me
```

Optional systemd user service:

```sh
mkdir -p ~/.config/win-notify-agent ~/.config/systemd/user
printf 'WIN_NOTIFY_LISTEN=192.168.122.1:17371\nWIN_NOTIFY_TOKEN=change-me\n' > ~/.config/win-notify-agent/server.env
cp linux/win-notify-server.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now win-notify-server.service
```

On the Windows VM:

```powershell
.\windows\win-notify-client.ps1 -Server http://192.168.122.1:17371/notify -Token change-me -Test
```

For stdin testing:

```powershell
Get-Date | .\windows\win-notify-client.ps1 -Server http://192.168.122.1:17371/notify -Token change-me -Stdin
```

For toast forwarding, first request Windows notification access interactively:

```powershell
.\windows\win-notify-client.ps1 -Server http://192.168.122.1:17371/notify -Token change-me -RequestAccess -Once
```

Then run the client:

```powershell
.\windows\win-notify-client.ps1 -Server http://192.168.122.1:17371/notify -Token change-me
```

By default the client also listens for taskbar button flash alerts. This helps with apps that request taskbar attention instead of sending Windows toast notifications. Disable this source with:

```powershell
.\windows\win-notify-client.ps1 -Server http://192.168.122.1:17371/notify -Token change-me -NoTaskbarFlash
```

## Windows startup

Install the client as a per-user scheduled task that starts at logon:

```powershell
.\windows\install-startup.ps1 -Server http://192.168.122.1:17371/notify -Token change-me -RequestAccessNow
```

Pass `-NoTaskbarFlash` to disable taskbar flash forwarding.

The installer also starts the task immediately unless `-NoStartNow` is passed. Check the background client log with:

```powershell
Get-Content "$env:LOCALAPPDATA\WinNotifyAgent\agent.log" -Tail 50
```

Remove it:

```powershell
.\windows\uninstall-startup.ps1
```

## Notes

- `192.168.122.1` is the usual host address on libvirt's default NAT network. Check your VM network if that differs.
- The server should only listen on a trusted VM-facing address or localhost with port forwarding.
- Use a non-empty token. The token is bearer-style authentication, not encryption.
- Windows toast forwarding depends on Windows granting notification listener access. `-Test` and `-Stdin` only verify the transport path.
- Taskbar flash forwarding only detects that an app requested attention; it does not read the message content. The client suppresses taskbar flash events for sources already seen through toast forwarding and rate-limits taskbar flash forwarding to one event per process every five minutes.
