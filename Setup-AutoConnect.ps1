# ============================================================================
# WireGuard Auto-Connect — Setup Script
# ============================================================================
# Run this ONCE as Administrator to:
#   1. Validate prerequisites (WireGuard installed, config file exists)
#   2. Install the WireGuard tunnel as a Windows service (Manual startup)
#   3. Create a scheduled task that runs the monitor script at system startup
#   4. Start the monitor immediately
#
# USAGE (from elevated PowerShell):
#   .\Setup-AutoConnect.ps1
# ============================================================================

#Requires -RunAsAdministrator

param(
    [string]$TrustedSSID      = "",
    [string]$TunnelConfigPath = "",
    [string]$ScriptPath       = ""
)

$ErrorActionPreference = "Stop"

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " WireGuard Auto-Connect - Setup" -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""

# ---- Locate the main script ----
if (-not $ScriptPath) {
    $ScriptPath = Join-Path $PSScriptRoot "WireGuard-AutoConnect.ps1"
}

if (-not (Test-Path $ScriptPath)) {
    Write-Host "ERROR: Main script not found at $ScriptPath" -ForegroundColor Red
    Write-Host "Place WireGuard-AutoConnect.ps1 in the same directory as this setup script."
    exit 1
}

Write-Host "`[OK`] Main script found: $ScriptPath" -ForegroundColor Green

# ---- Check WireGuard installation ----
$wgExe = Join-Path $env:ProgramFiles "WireGuard\wireguard.exe"
if (-not (Test-Path $wgExe)) {
    Write-Host "ERROR: WireGuard is not installed." -ForegroundColor Red
    Write-Host "Download from: https://www.wireguard.com/install/"
    exit 1
}

Write-Host "`[OK`] WireGuard found: $wgExe" -ForegroundColor Green

# ---- Read the main script to get current config values ----
$scriptContent = Get-Content -Path $ScriptPath -Raw

# Extract defaults from the script
$defaultSSID = if ($scriptContent -match '\$TrustedSSID\s*=\s*"(.+?)"') { $Matches[1] } else { "" }
$defaultConfig = if ($scriptContent -match '\$TunnelConfigPath\s*=\s*"(.+?)"') { $Matches[1] -replace '\$PSScriptRoot', $PSScriptRoot } else { "" }
$defaultTunnel = if ($scriptContent -match '\$TunnelName\s*=\s*"(.+?)"') { $Matches[1] } else { "wg0" }

# ---- Prompt for configuration if not provided ----
Write-Host ""
if (-not $TrustedSSID) {
    $prompt = "Enter your trusted Wi-Fi SSID"
    if ($defaultSSID -and $defaultSSID -ne "MyHomeWiFi") {
        $prompt += " [$defaultSSID]"
    }
    $TrustedSSID = Read-Host $prompt
    if (-not $TrustedSSID -and $defaultSSID -and $defaultSSID -ne "MyHomeWiFi") {
        $TrustedSSID = $defaultSSID
    }
    if (-not $TrustedSSID) {
        Write-Host "ERROR: Trusted SSID is required." -ForegroundColor Red
        exit 1
    }
}

if (-not $TunnelConfigPath) {
    $prompt = "Enter full path to your WireGuard .conf file"
    # Look for any .conf files in the script directory
    $localConfs = Get-ChildItem -Path $PSScriptRoot -Filter "*.conf" -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'wg0.conf.example' }
    if ($localConfs -and $localConfs.Count -eq 1) {
        $defaultConfig = $localConfs[0].FullName
    }
    if ($defaultConfig) {
        $prompt += " [$defaultConfig]"
    }
    $TunnelConfigPath = Read-Host $prompt
    if (-not $TunnelConfigPath -and $defaultConfig) {
        $TunnelConfigPath = $defaultConfig
    }
    if (-not $TunnelConfigPath) {
        Write-Host "ERROR: Tunnel config path is required." -ForegroundColor Red
        exit 1
    }
}

if (-not (Test-Path $TunnelConfigPath)) {
    Write-Host "ERROR: Config file not found: $TunnelConfigPath" -ForegroundColor Red
    exit 1
}

Write-Host "`[OK`] Tunnel config found: $TunnelConfigPath" -ForegroundColor Green

# Derive tunnel name from config filename
$TunnelName = [System.IO.Path]::GetFileNameWithoutExtension($TunnelConfigPath)
$ServiceName = "WireGuardTunnel`$$TunnelName"

Write-Host ""
Write-Host "Configuration:" -ForegroundColor Yellow
Write-Host "  Trusted SSID  : $TrustedSSID"
Write-Host "  Tunnel config : $TunnelConfigPath"
Write-Host "  Tunnel name   : $TunnelName"
Write-Host "  Service name  : $ServiceName"
Write-Host ""

# ---- Update the main script with the user's configuration ----
Write-Host "Updating configuration in main script ..." -ForegroundColor Yellow

# Also update tray icon script tunnel name
$trayScriptPath = Join-Path $PSScriptRoot "WireGuard-TrayIcon.ps1"
$updatedContent = $scriptContent
$updatedContent = $updatedContent -replace '(\$TrustedSSID\s*=\s*)".+?"', "`$1`"$TrustedSSID`""
$updatedContent = $updatedContent -replace '(\$TunnelConfigPath\s*=\s*)".+?"', "`$1`"$TunnelConfigPath`""
$updatedContent = $updatedContent -replace '(\$TunnelName\s*=\s*)".+?"', "`$1`"$TunnelName`""

Set-Content -Path $ScriptPath -Value $updatedContent -Encoding UTF8
Write-Host "`[OK`] Main script updated with your configuration." -ForegroundColor Green

# Update tray icon script with tunnel name
if (Test-Path $trayScriptPath) {
    $trayContent = Get-Content -Path $trayScriptPath -Raw
    $trayContent = $trayContent -replace '(\$TunnelName\s*=\s*)".+?"', "`$1`"$TunnelName`""
    Set-Content -Path $trayScriptPath -Value $trayContent -Encoding UTF8
    Write-Host "`[OK`] Tray icon script updated." -ForegroundColor Green
}

# ---- Install the WireGuard tunnel as a service ----
Write-Host ""
Write-Host "Installing WireGuard tunnel service ..." -ForegroundColor Yellow

$existingService = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
if ($existingService) {
    Write-Host "Tunnel service '$ServiceName' already exists (Status: $($existingService.Status))."
    if ($existingService.Status -eq "Running") {
        Write-Host "Stopping existing service ..."
        Stop-Service -Name $ServiceName -Force
    }
}
else {
    Write-Host "Running: wireguard.exe /installtunnelservice `"$TunnelConfigPath`""
    $process = Start-Process -FilePath $wgExe -ArgumentList "/installtunnelservice", "`"$TunnelConfigPath`"" `
                             -Wait -PassThru -NoNewWindow
    if ($process.ExitCode -ne 0) {
        Write-Host "ERROR: Failed to install tunnel service (exit code $($process.ExitCode))." -ForegroundColor Red
        exit 1
    }
    Start-Sleep -Seconds 3
    Write-Host "`[OK`] Tunnel service installed." -ForegroundColor Green
}

# Set to Manual so our script controls start/stop
Set-Service -Name $ServiceName -StartupType Manual
Stop-Service -Name $ServiceName -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1
Write-Host "`[OK`] Service startup set to Manual (controlled by auto-connect script)." -ForegroundColor Green

# ---- Create the Scheduled Task ----
Write-Host ""
Write-Host "Creating scheduled task ..." -ForegroundColor Yellow

$TaskName = "WireGuard-AutoConnect"
$TaskDescription = "Monitors Wi-Fi network and automatically enables/disables WireGuard tunnel based on the connected SSID."

# Remove existing task if present
$existingTask = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($existingTask) {
    Write-Host "Removing existing scheduled task '$TaskName' ..."
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
}

# Build the task
$Action = New-ScheduledTaskAction `
    -Execute "powershell.exe" `
    -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ScriptPath`""

# Trigger at system startup (runs before any user logs in)
$TriggerStartup = New-ScheduledTaskTrigger -AtStartup

# Also trigger at logon of any user (backup trigger)
$TriggerLogon = New-ScheduledTaskTrigger -AtLogOn

# Run as SYSTEM with highest privileges
$Principal = New-ScheduledTaskPrincipal `
    -UserId "NT AUTHORITY\SYSTEM" `
    -RunLevel Highest `
    -LogonType ServiceAccount

# Settings: restart on failure, don't stop if running long, allow start on batteries
$Settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1) `
    -ExecutionTimeLimit (New-TimeSpan -Days 0) `
    -StartWhenAvailable

Register-ScheduledTask `
    -TaskName $TaskName `
    -Description $TaskDescription `
    -Action $Action `
    -Trigger @($TriggerStartup, $TriggerLogon) `
    -Principal $Principal `
    -Settings $Settings | Out-Null

Write-Host "`[OK`] Scheduled task '$TaskName' created." -ForegroundColor Green
Write-Host "     Triggers: At system startup + At any user logon" -ForegroundColor DarkGray
Write-Host "     Runs as : NT AUTHORITY\SYSTEM (elevated)" -ForegroundColor DarkGray

# ---- Create Tray Icon Scheduled Task (runs as current user) ----
$TrayTaskName = "WireGuard-AutoConnect-TrayIcon"

if (Test-Path $trayScriptPath) {
    Write-Host ""
    Write-Host "Setting up system tray icon ..." -ForegroundColor Yellow

    $existingTrayTask = Get-ScheduledTask -TaskName $TrayTaskName -ErrorAction SilentlyContinue
    if ($existingTrayTask) {
        Unregister-ScheduledTask -TaskName $TrayTaskName -Confirm:$false
    }

    $TrayAction = New-ScheduledTaskAction `
        -Execute "powershell.exe" `
        -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$trayScriptPath`""

    $TrayTrigger = New-ScheduledTaskTrigger -AtLogOn

    $TraySettings = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit (New-TimeSpan -Days 0) `
        -RestartCount 3 `
        -RestartInterval (New-TimeSpan -Minutes 1)

    Register-ScheduledTask `
        -TaskName $TrayTaskName `
        -Description "WireGuard Auto-Connect system tray status icon" `
        -Action $TrayAction `
        -Trigger $TrayTrigger `
        -Settings $TraySettings `
        -RunLevel Limited | Out-Null

    Write-Host "`[OK`] Tray icon task created (runs at user logon)." -ForegroundColor Green
}

# ---- Optionally start now ----
Write-Host ""
$startNow = Read-Host "Start the auto-connect monitor now? (Y/n)"
if ($startNow -ne 'n' -and $startNow -ne 'N') {
    Write-Host "Starting scheduled task ..."
    Start-ScheduledTask -TaskName $TaskName
    Start-Sleep -Seconds 2

    $taskInfo = Get-ScheduledTaskInfo -TaskName $TaskName
    if ($taskInfo.LastTaskResult -eq 267009 -or (Get-ScheduledTask -TaskName $TaskName).State -eq "Running") {
        Write-Host "`[OK`] Monitor is now running." -ForegroundColor Green
    }
    else {
        Write-Host "WARN: Task may not have started. Check Task Scheduler for details." -ForegroundColor Yellow
    }

    # Also launch the tray icon
    if (Test-Path $trayScriptPath) {
        Write-Host "Launching tray icon ..."
        Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$trayScriptPath`""
        Write-Host "`[OK`] Tray icon launched." -ForegroundColor Green
    }
}

# ---- Summary ----
Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Setup Complete" -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "The WireGuard tunnel will now:" -ForegroundColor White
Write-Host "  - DISCONNECT when connected to '$TrustedSSID'" -ForegroundColor Green
Write-Host "  - CONNECT    when on any other network (or no Wi-Fi)" -ForegroundColor Green
Write-Host ""
Write-Host "Logs: $env:ProgramData\WireGuard-AutoConnect\service.log" -ForegroundColor DarkGray
Write-Host ""
Write-Host 'Management commands:' -ForegroundColor Yellow
Write-Host '  View status : Get-ScheduledTask -TaskName ''WireGuard-AutoConnect'' | Select State'
Write-Host '  View logs   : Get-Content "$env:ProgramData\WireGuard-AutoConnect\service.log" -Tail 20'
Write-Host '  Stop monitor: Stop-ScheduledTask -TaskName ''WireGuard-AutoConnect'''
Write-Host '  Start monitor: Start-ScheduledTask -TaskName ''WireGuard-AutoConnect'''
Write-Host '  Remove all  : .\Uninstall-AutoConnect.ps1'
Write-Host ''
