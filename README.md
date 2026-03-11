# WireGuard Auto-Connect for Windows 11

Automatically enables a WireGuard VPN tunnel when you leave a trusted Wi-Fi network, and disables it when you reconnect. Fully automated — no user interaction required after setup. Includes a system tray icon with status notifications.

## How It Works

1. A PowerShell script runs as a background service (via Task Scheduler)
2. Every 10 seconds, it checks the current Wi-Fi SSID using `netsh wlan show interfaces`
3. **On trusted Wi-Fi** → WireGuard tunnel is stopped
4. **On any other network (or no Wi-Fi / Ethernet)** → WireGuard tunnel is started
5. The tunnel runs as a standard Windows service (`WireGuardTunnel$<name>`)

## Prerequisites

- **Windows 11** (also works on Windows 10)
- **WireGuard for Windows** installed from [wireguard.com/install](https://www.wireguard.com/install/)
- A WireGuard **tunnel configuration file** (`.conf`) — get this from your VPN provider or generate it yourself
- **Administrator access** on the machine

## Files

| File | Purpose |
|------|---------|
| `WireGuard-AutoConnect.ps1` | Main monitor script (runs continuously) |
| `WireGuard-TrayIcon.ps1` | System tray icon — shows VPN status, notifications, right-click menu |
| `Setup-AutoConnect.ps1` | One-time setup: installs service + scheduled tasks |
| `Uninstall-AutoConnect.ps1` | Removes scheduled tasks and optionally the tunnel service |
| `wg0.conf.example` | Example WireGuard config — copy to `wg0.conf` and fill in your values |

## Quick Start

### 1. Create your WireGuard config file

Copy `wg0.conf.example` to `wg0.conf` in the same folder and fill in your private key, server public key, and endpoint:

```powershell
Copy-Item wg0.conf.example wg0.conf
notepad wg0.conf
```

The setup script will auto-detect any `.conf` file in the script directory.

### 2. Copy these scripts to the target machine

Place all files in a permanent directory, e.g. `C:\Scripts\WireGuard-AutoConnect\`

> **Important:** Don't move the scripts after setup — the scheduled task references the file path.

### 3. Run the setup script

Open **PowerShell as Administrator** and run:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
cd C:\Scripts\WireGuard-AutoConnect
.\Setup-AutoConnect.ps1
```

The setup will:
- Ask for your trusted Wi-Fi SSID
- Ask for the path to your `.conf` file
- Install the WireGuard tunnel as a Windows service (set to Manual start)
- Create a scheduled task that runs the monitor at system startup as `NT AUTHORITY\SYSTEM`
- Create a scheduled task for the tray icon (runs at user logon)
- Optionally start the monitor and tray icon immediately

### 4. That's it

The script will now run automatically on every boot, before any user logs in. No interaction needed.

## Configuration

Edit the variables at the top of `WireGuard-AutoConnect.ps1`:

| Variable | Default | Description |
|----------|---------|-------------|
| `$TrustedSSID` | `"MyHomeWiFi"` | SSID of the Wi-Fi network where VPN should be **off** |
| `$TunnelName` | `"wg0"` | Tunnel name (must match your `.conf` filename) |
| `$TunnelConfigPath` | `$PSScriptRoot\wg0.conf` | Full path to the WireGuard config (defaults to same folder as script) |
| `$CheckIntervalSec` | `10` | Poll interval in seconds |
| `$LogFile` | `%ProgramData%\...` | Log file path |
| `$MaxLogSizeMB` | `5` | Log rotation threshold |

## System Tray Icon

The tray icon (`WireGuard-TrayIcon.ps1`) runs in the user's session and provides:

- **Green shield** (W) — VPN connected
- **Red shield** (W) — VPN disconnected
- **Grey shield** (?) — Status unknown / service not installed
- **Balloon notifications** when the tunnel connects or disconnects
- **Right-click menu** — view status, open logs, open WireGuard GUI, force start/stop tunnel, exit
- **Double-click** — opens the log file

The tray icon is registered as a separate scheduled task (`WireGuard-AutoConnect-TrayIcon`) that runs at user logon.

## Management

```powershell
# View task status
Get-ScheduledTask -TaskName 'WireGuard-AutoConnect' | Select-Object State

# View recent logs
Get-Content "$env:ProgramData\WireGuard-AutoConnect\service.log" -Tail 30

# Stop the monitor
Stop-ScheduledTask -TaskName 'WireGuard-AutoConnect'

# Start the monitor
Start-ScheduledTask -TaskName 'WireGuard-AutoConnect'

# Check tunnel service status
Get-Service -Name 'WireGuardTunnel$wg0'
```

## Uninstall

Run as Administrator:

```powershell
.\Uninstall-AutoConnect.ps1
```

This removes the scheduled task and optionally the tunnel service and logs.

## Behavior Details

| Scenario | Tunnel State |
|----------|-------------|
| Connected to trusted SSID | **OFF** |
| Connected to any other Wi-Fi | **ON** |
| No Wi-Fi connection (e.g. Ethernet only) | **ON** |
| Wi-Fi adapter disabled/absent | **ON** |
| Machine just booted (no network yet) | **ON** (will re-evaluate once connected) |

## Technical Details

- **SSID detection** uses `netsh wlan show interfaces` — this is the authoritative source for the connected SSID on Windows (more reliable than `Get-NetConnectionProfile` which returns the NLM network name, not the SSID)
- **Tunnel management** uses the standard Windows Service Control Manager — WireGuard tunnels installed via `wireguard /installtunnelservice` create a service named `WireGuardTunnel$<name>` that responds to `Start-Service`/`Stop-Service`
- **The scheduled task** runs as `NT AUTHORITY\SYSTEM` at system startup, so it works even before user logon and survives user logoff
- **State change logging** only logs when the network state actually changes (trusted ↔ untrusted), avoiding log spam
- **Log rotation** automatically archives the log file when it exceeds the configured size

## Troubleshooting

**Task isn't starting:**
```powershell
# Check task last run result
Get-ScheduledTaskInfo -TaskName 'WireGuard-AutoConnect'
```

**Tunnel won't start:**
- Ensure the `.conf` file is valid — test it manually in the WireGuard GUI first
- Check the log file for errors
- Verify the service exists: `Get-Service -Name 'WireGuardTunnel$wg0'`

**Wrong SSID detected:**
```powershell
# See what Windows reports as current SSID
netsh wlan show interfaces | Select-String "SSID"
```
The SSID in your config must exactly match (case-sensitive) what this command shows.

**Execution policy blocking scripts:**
The scheduled task uses `-ExecutionPolicy Bypass` so this should not be an issue. If running manually:
```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
```
