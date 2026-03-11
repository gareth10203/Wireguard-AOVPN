# ============================================================================
# WireGuard Auto-Connect for Windows 11
# ============================================================================
# Automatically enables WireGuard when NOT connected to a trusted Wi-Fi network.
# Disables WireGuard when connected to the trusted network.
#
# REQUIREMENTS:
#   - WireGuard for Windows installed (default: C:\Program Files\WireGuard\)
#   - A WireGuard tunnel config (.conf) file
#   - Must run as Administrator (tunnel services require elevation)
#
# HOW IT WORKS:
#   - Polls the current Wi-Fi SSID every N seconds using 'netsh wlan show interfaces'
#   - If the SSID matches the trusted network → stops the WireGuard tunnel service
#   - If the SSID does NOT match (or no Wi-Fi) → starts the WireGuard tunnel service
#   - The tunnel is managed as a Windows service (WireGuardTunnel$<name>)
#   - All actions are logged to a file with timestamps
# ============================================================================

# ---- CONFIGURATION - EDIT THESE ----
$TrustedSSID       = "MyHomeWiFi"                                          # Your trusted Wi-Fi network name (exact SSID)
$TunnelName        = "wg0"                                                 # Name of your WireGuard tunnel (filename without .conf)
$TunnelConfigPath  = "$PSScriptRoot\wg0.conf"                             # Full path to your .conf file (used for initial install only)
$CheckIntervalSec  = 10                                                    # How often to check the network (seconds)
$LogFile           = "$env:ProgramData\WireGuard-AutoConnect\service.log"  # Log file location
$MaxLogSizeMB      = 5                                                     # Rotate log when it exceeds this size
# ---- END CONFIGURATION ----

# Derived
$ServiceName = "WireGuardTunnel`$$TunnelName"

# ============================================================================
# Functions
# ============================================================================

function Write-Log {
    param([string]$Message)
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $entry = "[$timestamp] $Message"
    Write-Output $entry

    # Ensure log directory exists
    $logDir = Split-Path -Path $LogFile -Parent
    if (-not (Test-Path $logDir)) {
        New-Item -Path $logDir -ItemType Directory -Force | Out-Null
    }

    # Rotate log if too large
    if (Test-Path $LogFile) {
        $logSize = (Get-Item $LogFile).Length / 1MB
        if ($logSize -ge $MaxLogSizeMB) {
            $archivePath = $LogFile -replace '\.log$', ("-{0}.log" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
            Move-Item -Path $LogFile -Destination $archivePath -Force
            "[$timestamp] Log rotated. Previous log archived to $archivePath" | Out-File -FilePath $LogFile -Encoding UTF8
        }
    }

    $entry | Out-File -FilePath $LogFile -Append -Encoding UTF8
}

function Get-CurrentSSID {
    <#
    .SYNOPSIS
        Returns the SSID of the currently connected Wi-Fi network, or $null if not connected.
    .NOTES
        Uses 'netsh wlan show interfaces' which outputs lines like:
            SSID                   : MyNetworkName
        We must match SSID but NOT BSSID (which appears on the next line).
    #>
    try {
        $output = netsh wlan show interfaces 2>&1

        if ($LASTEXITCODE -ne 0) {
            Write-Log "WARN: netsh wlan show interfaces failed (exit code $LASTEXITCODE). Wi-Fi adapter may be absent."
            return $null
        }

        # Match lines where the field name is exactly "SSID" (not "BSSID")
        # Format: "    SSID                   : NetworkName"
        foreach ($line in $output) {
            if ($line -match '^\s+SSID\s+:\s+(.+)$' -and $line -notmatch 'BSSID') {
                return $Matches[1].Trim()
            }
        }

        # No SSID found — not connected to Wi-Fi
        return $null
    }
    catch {
        Write-Log "ERROR: Failed to query Wi-Fi status: $_"
        return $null
    }
}

function Get-TunnelServiceStatus {
    <#
    .SYNOPSIS
        Returns the status of the WireGuard tunnel service.
        Possible: 'Running', 'Stopped', 'NotInstalled', or other service states.
    #>
    try {
        $svc = Get-Service -Name $ServiceName -ErrorAction Stop
        return $svc.Status.ToString()
    }
    catch {
        return "NotInstalled"
    }
}

function Install-TunnelService {
    <#
    .SYNOPSIS
        Installs the WireGuard tunnel as a Windows service using wireguard.exe /installtunnelservice.
        This also starts the tunnel immediately.
    #>
    if (-not (Test-Path $TunnelConfigPath)) {
        Write-Log "ERROR: Tunnel config not found at $TunnelConfigPath"
        return $false
    }

    $wgExe = Join-Path $env:ProgramFiles "WireGuard\wireguard.exe"
    if (-not (Test-Path $wgExe)) {
        Write-Log "ERROR: wireguard.exe not found at $wgExe. Is WireGuard installed?"
        return $false
    }

    Write-Log "Installing tunnel service from $TunnelConfigPath ..."
    $process = Start-Process -FilePath $wgExe -ArgumentList "/installtunnelservice", "`"$TunnelConfigPath`"" `
                             -Wait -PassThru -NoNewWindow
    if ($process.ExitCode -eq 0) {
        Write-Log "Tunnel service '$ServiceName' installed and started."
        # Set startup type to Manual so our script controls it, not Windows auto-start
        Start-Sleep -Seconds 2
        try {
            Set-Service -Name $ServiceName -StartupType Manual
            Write-Log "Service startup type set to Manual."
        }
        catch {
            Write-Log "WARN: Could not set startup type to Manual: $_"
        }
        return $true
    }
    else {
        Write-Log "ERROR: wireguard /installtunnelservice exited with code $($process.ExitCode)"
        return $false
    }
}

function Start-Tunnel {
    <#
    .SYNOPSIS
        Ensures the WireGuard tunnel is running.
    #>
    $status = Get-TunnelServiceStatus

    switch ($status) {
        "Running" {
            # Already running, nothing to do
            return
        }
        "Stopped" {
            Write-Log "Starting tunnel service '$ServiceName' ..."
            try {
                Start-Service -Name $ServiceName -ErrorAction Stop
                Write-Log "Tunnel started successfully."
            }
            catch {
                Write-Log "ERROR: Failed to start tunnel service: $_"
            }
        }
        "NotInstalled" {
            Write-Log "Tunnel service not found. Attempting initial install ..."
            Install-TunnelService | Out-Null
        }
        default {
            Write-Log "WARN: Tunnel service in unexpected state '$status'. Attempting restart ..."
            try {
                Restart-Service -Name $ServiceName -ErrorAction Stop
                Write-Log "Tunnel restarted successfully."
            }
            catch {
                Write-Log "ERROR: Failed to restart tunnel service: $_"
            }
        }
    }
}

function Stop-Tunnel {
    <#
    .SYNOPSIS
        Ensures the WireGuard tunnel is stopped.
    #>
    $status = Get-TunnelServiceStatus

    switch ($status) {
        "Stopped" {
            # Already stopped, nothing to do
            return
        }
        "Running" {
            Write-Log "Stopping tunnel service '$ServiceName' ..."
            try {
                Stop-Service -Name $ServiceName -Force -ErrorAction Stop
                Write-Log "Tunnel stopped successfully."
            }
            catch {
                Write-Log "ERROR: Failed to stop tunnel service: $_"
            }
        }
        "NotInstalled" {
            # Not installed, nothing to stop
            return
        }
        default {
            Write-Log "WARN: Tunnel service in unexpected state '$status'. Attempting stop ..."
            try {
                Stop-Service -Name $ServiceName -Force -ErrorAction Stop
                Write-Log "Tunnel stopped."
            }
            catch {
                Write-Log "ERROR: Failed to stop tunnel: $_"
            }
        }
    }
}

# ============================================================================
# Main Loop
# ============================================================================

Write-Log "========================================"
Write-Log "WireGuard Auto-Connect starting"
Write-Log "Trusted SSID  : $TrustedSSID"
Write-Log "Tunnel name   : $TunnelName"
Write-Log "Service name  : $ServiceName"
Write-Log "Check interval: ${CheckIntervalSec}s"
Write-Log "========================================"

# Track previous state to only log on changes
$previousState = $null

while ($true) {
    $currentSSID = Get-CurrentSSID

    if ($currentSSID -eq $TrustedSSID) {
        # On trusted network — tunnel should be OFF
        $currentState = "trusted"
        if ($currentState -ne $previousState) {
            Write-Log "Connected to trusted network '$currentSSID'. Ensuring tunnel is OFF."
        }
        Stop-Tunnel
    }
    else {
        # Not on trusted network (or no Wi-Fi at all) — tunnel should be ON
        $currentState = "untrusted"
        if ($currentState -ne $previousState) {
            if ($null -eq $currentSSID) {
                Write-Log "No Wi-Fi connection detected. Ensuring tunnel is ON."
            }
            else {
                Write-Log "Connected to untrusted network '$currentSSID'. Ensuring tunnel is ON."
            }
        }
        Start-Tunnel
    }

    $previousState = $currentState
    Start-Sleep -Seconds $CheckIntervalSec
}
