# ============================================================================
# WireGuard Auto-Connect - System Tray Icon
# ============================================================================
# Lightweight companion that shows VPN status in the system tray.
# Runs in the user's session (not as SYSTEM) so it can display UI.
#
# Features:
#   - Green shield icon  = VPN connected
#   - Red shield icon    = VPN disconnected
#   - Balloon notifications on state changes
#   - Right-click menu: status, open logs, start/stop, exit
# ============================================================================

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ---- Configuration ----
$TunnelName  = "wg0"
$LogFile     = "$env:ProgramData\WireGuard-AutoConnect\service.log"
$PollSeconds = 5
# ---- End Configuration ----

$ServiceName = "WireGuardTunnel`$$TunnelName"

# ============================================================================
# Icon Generation (no external files needed)
# ============================================================================

function New-ShieldIcon {
    param(
        [System.Drawing.Color]$FillColor,
        [string]$Letter = ""
    )

    $bmp = New-Object System.Drawing.Bitmap(16, 16)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)

    # Draw a shield shape
    $points = @(
        [System.Drawing.PointF]::new(8, 1),
        [System.Drawing.PointF]::new(14, 3),
        [System.Drawing.PointF]::new(14, 8),
        [System.Drawing.PointF]::new(8, 15),
        [System.Drawing.PointF]::new(2, 8),
        [System.Drawing.PointF]::new(2, 3)
    )

    $brush = New-Object System.Drawing.SolidBrush($FillColor)
    $g.FillPolygon($brush, $points)

    # Draw border
    $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(60, 0, 0, 0), 1)
    $g.DrawPolygon($pen, $points)

    # Draw letter in center
    if ($Letter) {
        $font = New-Object System.Drawing.Font("Segoe UI", 7, [System.Drawing.FontStyle]::Bold)
        $textBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
        $sf = New-Object System.Drawing.StringFormat
        $sf.Alignment = [System.Drawing.StringAlignment]::Center
        $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
        $rect = New-Object System.Drawing.RectangleF(0, 1, 16, 14)
        $g.DrawString($Letter, $font, $textBrush, $rect, $sf)
        $font.Dispose()
        $textBrush.Dispose()
        $sf.Dispose()
    }

    $pen.Dispose()
    $brush.Dispose()
    $g.Dispose()

    $hIcon = $bmp.GetHicon()
    $icon = [System.Drawing.Icon]::FromHandle($hIcon)
    return $icon
}

# Create icons for each state
$iconConnected    = New-ShieldIcon -FillColor ([System.Drawing.Color]::FromArgb(255, 76, 175, 80))  -Letter "W"   # Green
$iconDisconnected = New-ShieldIcon -FillColor ([System.Drawing.Color]::FromArgb(255, 244, 67, 54))  -Letter "W"   # Red
$iconUnknown      = New-ShieldIcon -FillColor ([System.Drawing.Color]::FromArgb(255, 158, 158, 158)) -Letter "?"  # Grey

# ============================================================================
# System Tray Setup
# ============================================================================

$notifyIcon = New-Object System.Windows.Forms.NotifyIcon
$notifyIcon.Icon = $iconUnknown
$notifyIcon.Text = "WireGuard Auto-Connect - Checking..."
$notifyIcon.Visible = $true

# ---- Context Menu ----
$contextMenu = New-Object System.Windows.Forms.ContextMenuStrip

$menuStatus = New-Object System.Windows.Forms.ToolStripMenuItem
$menuStatus.Text = "Status: Checking..."
$menuStatus.Enabled = $false
$contextMenu.Items.Add($menuStatus) | Out-Null

$contextMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

$menuOpenLog = New-Object System.Windows.Forms.ToolStripMenuItem
$menuOpenLog.Text = "Open Log File"
$menuOpenLog.Add_Click({
    if (Test-Path $LogFile) {
        Start-Process notepad.exe -ArgumentList $LogFile
    }
    else {
        [System.Windows.Forms.MessageBox]::Show("Log file not found at:`n$LogFile", "WireGuard Auto-Connect", "OK", "Information")
    }
})
$contextMenu.Items.Add($menuOpenLog) | Out-Null

$menuOpenWG = New-Object System.Windows.Forms.ToolStripMenuItem
$menuOpenWG.Text = "Open WireGuard"
$menuOpenWG.Add_Click({
    $wgExe = Join-Path $env:ProgramFiles "WireGuard\wireguard.exe"
    if (Test-Path $wgExe) {
        Start-Process $wgExe
    }
})
$contextMenu.Items.Add($menuOpenWG) | Out-Null

$contextMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

$menuStartTunnel = New-Object System.Windows.Forms.ToolStripMenuItem
$menuStartTunnel.Text = "Force Start Tunnel"
$menuStartTunnel.Add_Click({
    try {
        Start-Process powershell.exe -ArgumentList "-NoProfile -Command Start-Service -Name '$ServiceName'" -Verb RunAs -WindowStyle Hidden
        $notifyIcon.ShowBalloonTip(3000, "WireGuard", "Starting tunnel...", [System.Windows.Forms.ToolTipIcon]::Info)
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show("Failed to start tunnel. Run as Administrator.", "Error", "OK", "Error")
    }
})
$contextMenu.Items.Add($menuStartTunnel) | Out-Null

$menuStopTunnel = New-Object System.Windows.Forms.ToolStripMenuItem
$menuStopTunnel.Text = "Force Stop Tunnel"
$menuStopTunnel.Add_Click({
    try {
        Start-Process powershell.exe -ArgumentList "-NoProfile -Command Stop-Service -Name '$ServiceName' -Force" -Verb RunAs -WindowStyle Hidden
        $notifyIcon.ShowBalloonTip(3000, "WireGuard", "Stopping tunnel...", [System.Windows.Forms.ToolTipIcon]::Info)
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show("Failed to stop tunnel. Run as Administrator.", "Error", "OK", "Error")
    }
})
$contextMenu.Items.Add($menuStopTunnel) | Out-Null

$contextMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

$menuExit = New-Object System.Windows.Forms.ToolStripMenuItem
$menuExit.Text = "Exit Tray Icon"
$menuExit.Add_Click({
    $notifyIcon.Visible = $false
    $notifyIcon.Dispose()
    [System.Windows.Forms.Application]::Exit()
})
$contextMenu.Items.Add($menuExit) | Out-Null

$notifyIcon.ContextMenuStrip = $contextMenu

# Double-click to open log
$notifyIcon.Add_DoubleClick({
    if (Test-Path $LogFile) {
        Start-Process notepad.exe -ArgumentList $LogFile
    }
})

# ============================================================================
# Status Polling Timer
# ============================================================================

$previousStatus = $null

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = $PollSeconds * 1000
$timer.Add_Tick({
    try {
        $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue

        if ($null -eq $svc) {
            $status = "Not Installed"
            $notifyIcon.Icon = $iconUnknown
            $tooltip = "WireGuard: Tunnel service not installed"
        }
        elseif ($svc.Status -eq 'Running') {
            $status = "Connected"
            $notifyIcon.Icon = $iconConnected
            $tooltip = "WireGuard: Connected ($TunnelName)"
        }
        else {
            $status = "Disconnected"
            $notifyIcon.Icon = $iconDisconnected
            $tooltip = "WireGuard: Disconnected"
        }

        # Update tooltip (max 63 chars)
        $notifyIcon.Text = $tooltip.Substring(0, [Math]::Min($tooltip.Length, 63))
        $menuStatus.Text = "Status: $status"

        # Show balloon notification on state change
        if ($null -ne $script:previousStatus -and $status -ne $script:previousStatus) {
            switch ($status) {
                "Connected" {
                    $notifyIcon.ShowBalloonTip(
                        5000,
                        "WireGuard VPN",
                        "Tunnel connected - traffic is protected",
                        [System.Windows.Forms.ToolTipIcon]::Info
                    )
                }
                "Disconnected" {
                    $notifyIcon.ShowBalloonTip(
                        5000,
                        "WireGuard VPN",
                        "Tunnel disconnected - on trusted network",
                        [System.Windows.Forms.ToolTipIcon]::Warning
                    )
                }
            }
        }

        $script:previousStatus = $status
    }
    catch {
        # Silently continue on errors
    }
})
$timer.Start()

# ============================================================================
# Run the message loop (blocks until Exit is clicked)
# ============================================================================

[System.Windows.Forms.Application]::Run()
