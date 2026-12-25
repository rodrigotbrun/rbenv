# Step 4/4 - Startup optimization: stop apps from launching at login (Steam, Discord,
# Spotify, Docker, etc.) and remove Explorer's startup delay.
# Run this PowerShell script as Administrator, ideally after 01-03 (installing an app
# can add a new startup entry, so run this last).
#
# Nothing is deleted except the Steam entry. Everything else is only *disabled* the same
# way Task Manager > Startup does it, so you can re-enable any item there.
# Edit $Keep to leave specific entries alone (case-insensitive regex on the entry name).

$ErrorActionPreference = "Continue"

$Keep = @(
    "SecurityHealth",   # Windows Security tray icon
    "Realtek|RtkAudUService"  # audio driver
)
$KeepTasks = @("MoveActiveHours", "ShowAllTrayIcons")

$Log = "C:\Setup\startup-optimize.log"
New-Item -Path (Split-Path $Log) -ItemType Directory -Force | Out-Null
"Startup optimization $(Get-Date -Format s)" | Out-File $Log

function Write-Change($message) {
    Write-Host "  $message"
    $message | Out-File $Log -Append
}

function Test-Keep($name) {
    foreach ($pattern in $Keep) { if ($name -match $pattern) { return $true } }
    return $false
}

# Marks an entry as disabled in StartupApproved (03 00 00 00 + FILETIME = disabled).
function Disable-StartupEntry($approvedKey, $name) {
    if (-not (Test-Path $approvedKey)) { New-Item -Path $approvedKey -Force | Out-Null }
    $bytes = [byte[]]((3, 0, 0, 0) + [BitConverter]::GetBytes([DateTime]::UtcNow.ToFileTimeUtc()))
    Set-ItemProperty -Path $approvedKey -Name $name -Value $bytes -Type Binary
}

$explorerKey = "Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved"

Write-Host "== Registry startup entries (Run keys) =="
$runKeys = @(
    @{ Run = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run";              Approved = "HKCU:\$explorerKey\Run" },
    @{ Run = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run";              Approved = "HKLM:\$explorerKey\Run" },
    @{ Run = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run";  Approved = "HKLM:\$explorerKey\Run32" }
)
foreach ($entry in $runKeys) {
    if (-not (Test-Path $entry.Run)) { continue }
    foreach ($name in (Get-Item $entry.Run).GetValueNames() | Where-Object { $_ }) {
        if (Test-Keep $name) { Write-Change "kept     $name"; continue }
        Disable-StartupEntry $entry.Approved $name
        Write-Change "disabled $name ($($entry.Run))"
    }
}

Write-Host "== Startup folders =="
$folders = @(
    @{ Path = [Environment]::GetFolderPath("Startup");       Approved = "HKCU:\$explorerKey\StartupFolder" },
    @{ Path = [Environment]::GetFolderPath("CommonStartup"); Approved = "HKLM:\$explorerKey\StartupFolder" }
)
foreach ($folder in $folders) {
    Get-ChildItem -Path $folder.Path -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne "desktop.ini" } |
        ForEach-Object {
            if (Test-Keep $_.BaseName) { Write-Change "kept     $($_.Name)"; return }
            Disable-StartupEntry $folder.Approved $_.Name
            Write-Change "disabled $($_.Name) ($($folder.Path))"
        }
}

Write-Host "== Steam =="
# Steam re-adds this itself only if you turn "Run Steam when my computer starts" back on.
$steamRun = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
if (Get-ItemProperty -Path $steamRun -Name "Steam" -ErrorAction SilentlyContinue) {
    Remove-ItemProperty -Path $steamRun -Name "Steam"
    Write-Change "removed  Steam autostart entry"
} else {
    Write-Change "Steam had no autostart entry"
}

Write-Host "== Scheduled tasks that run at logon (non-Microsoft) =="
Get-ScheduledTask -ErrorAction SilentlyContinue |
    Where-Object {
        $_.TaskPath -notlike "\Microsoft\*" -and
        $_.State -ne "Disabled" -and
        $_.TaskName -notin $KeepTasks -and
        ($_.Triggers | Where-Object { $_.CimClass.CimClassName -eq "MSFT_TaskLogonTrigger" })
    } |
    ForEach-Object {
        if (Test-Keep $_.TaskName) { Write-Change "kept     task $($_.TaskName)"; return }
        Disable-ScheduledTask -TaskName $_.TaskName -TaskPath $_.TaskPath -ErrorAction SilentlyContinue | Out-Null
        Write-Change "disabled task $($_.TaskPath)$($_.TaskName)"
    }

Write-Host "== Explorer / background apps =="
# No artificial delay before startup apps run.
$serialize = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize"
if (-not (Test-Path $serialize)) { New-Item -Path $serialize -Force | Out-Null }
Set-ItemProperty -Path $serialize -Name "StartupDelayInMSec" -Type DWord -Value 0
Write-Change "startup delay set to 0"

# Stop Store apps from running in the background.
$bg = "HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications"
if (-not (Test-Path $bg)) { New-Item -Path $bg -Force | Out-Null }
Set-ItemProperty -Path $bg -Name "GlobalUserDisabled" -Type DWord -Value 1
Write-Change "background apps disabled"

Write-Host ""
Write-Host "Step 4 completed. Log: $Log"
Write-Host "To undo an item: Task Manager > Startup apps > Enable."
Write-Host "Store apps (WhatsApp, Notion...) manage their own startup: Settings > Apps > Startup."
Write-Host "Reboot to apply."
Pause
