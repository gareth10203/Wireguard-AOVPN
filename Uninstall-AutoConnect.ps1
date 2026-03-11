# ============================================================================
# WireGuard Auto-Connect — Uninstall Script
# ============================================================================
# Removes the scheduled task and optionally the tunnel service.
# Run as Administrator.
# ============================================================================

#Requires -RunAsAdministrator

$TaskName = "WireGuard-AutoConnect"
$ErrorActionPreference = "SilentlyContinue"

Write-Host ""
Write-Host "WireGuard Auto-Connect - Uninstall" -ForegroundColor Cyan
Write-Host ""

# ---- Stop and remove scheduled task ----
$task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($task) {
    if ($task.State -eq "Running") {
        Write-Host "Stopping scheduled task ..."
        Stop-ScheduledTask -TaskName $TaskName
        Start-Sleep -Seconds 2
    }
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Host "`[OK`] Scheduled task '$TaskName' removed." -ForegroundColor Green
}
else {
    Write-Host "Scheduled task '$TaskName' not found (already removed)." -ForegroundColor DarkGray
}

# ---- Stop and remove tray icon task ----
$TrayTaskName = "WireGuard-AutoConnect-TrayIcon"
$trayTask = Get-ScheduledTask -TaskName $TrayTaskName -ErrorAction SilentlyContinue
if ($trayTask) {
    if ($trayTask.State -eq "Running") {
        Stop-ScheduledTask -TaskName $TrayTaskName
        Start-Sleep -Seconds 1
    }
    Unregister-ScheduledTask -TaskName $TrayTaskName -Confirm:$false
    Write-Host "`[OK`] Tray icon task '$TrayTaskName' removed." -ForegroundColor Green
}

# Kill any running tray icon processes
Get-Process -Name powershell, pwsh -ErrorAction SilentlyContinue | Where-Object {
    try { $_.CommandLine -match 'WireGuard-TrayIcon' } catch { $false }
} | Stop-Process -Force -ErrorAction SilentlyContinue

# ---- Find and stop any WireGuard tunnel services managed by this script ----
$wgServices = Get-Service -Name 'WireGuardTunnel$*' -ErrorAction SilentlyContinue
if ($wgServices) {
    Write-Host ""
    Write-Host "Found WireGuard tunnel service(s):" -ForegroundColor Yellow
    $wgServices | ForEach-Object { Write-Host "  - $($_.Name) ($($_.Status))" }
    Write-Host ""

    $removeTunnel = Read-Host "Remove these tunnel services as well? (y/N)"
    if ($removeTunnel -eq 'y' -or $removeTunnel -eq 'Y') {
        $wgExe = Join-Path $env:ProgramFiles "WireGuard\wireguard.exe"
        foreach ($svc in $wgServices) {
            $tunnelName = $svc.Name -replace '^WireGuardTunnel\$', ''
            if ($svc.Status -eq "Running") {
                Stop-Service -Name $svc.Name -Force -ErrorAction SilentlyContinue
                Start-Sleep -Seconds 1
            }
            if (Test-Path $wgExe) {
                Start-Process -FilePath $wgExe -ArgumentList "/uninstalltunnelservice", $tunnelName -Wait -NoNewWindow
                Write-Host "`[OK`] Tunnel service '$($svc.Name)' removed." -ForegroundColor Green
            }
            else {
                Write-Host "WARN: wireguard.exe not found. Manually remove service '$($svc.Name)' via WireGuard GUI." -ForegroundColor Yellow
            }
        }
    }
}

# ---- Clean up log directory ----
$logDir = "$env:ProgramData\WireGuard-AutoConnect"
if (Test-Path $logDir) {
    Write-Host ""
    $removeLogs = Read-Host "Remove log files at $logDir? (y/N)"
    if ($removeLogs -eq 'y' -or $removeLogs -eq 'Y') {
        Remove-Item -Path $logDir -Recurse -Force
        Write-Host "`[OK`] Log directory removed." -ForegroundColor Green
    }
}

Write-Host ""
Write-Host "Uninstall complete." -ForegroundColor Cyan
Write-Host ""
