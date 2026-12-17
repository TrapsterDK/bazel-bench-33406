# Records the runner state that matters for the results: OS build, volumes, elevation, symlink
# privilege, Developer Mode, NTFS delete semantics and Microsoft Defender.
param([string]$Mode = "default", [string]$Work = $env:RUNNER_TEMP)
$ErrorActionPreference = "Continue"

"== OS"
Get-CimInstance Win32_OperatingSystem | Format-List Caption, Version, BuildNumber
"ImageOS=$env:ImageOS ImageVersion=$env:ImageVersion"
"Processors=$env:NUMBER_OF_PROCESSORS"

"== Volumes"
Get-Volume | Where-Object DriveLetter | Format-Table DriveLetter, FileSystem, FileSystemLabel,
  @{n = "SizeGB"; e = { [math]::Round($_.Size / 1GB, 1) } },
  @{n = "FreeGB"; e = { [math]::Round($_.SizeRemaining / 1GB, 1) } } -AutoSize
"RUNNER_TEMP=$env:RUNNER_TEMP"

"== Elevation and symlink privilege"
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
"user=$($id.Name) elevated=$((New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"
whoami /priv | Select-String "SeCreateSymbolicLinkPrivilege"
$dev = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock" -ErrorAction SilentlyContinue
"DeveloperMode(AllowDevelopmentWithoutDevLicense)=$($dev.AllowDevelopmentWithoutDevLicense)"
fsutil behavior query SymlinkEvaluation
fsutil behavior query DisableDeleteNotify

"== Defender ($Mode)"
if ($Mode -eq "strict") {
  # Typical developer machine: real-time protection on, no path, process or extension exclusions.
  $p = Get-MpPreference
  foreach ($x in @($p.ExclusionPath)) { if ($x) { Remove-MpPreference -ExclusionPath $x } }
  foreach ($x in @($p.ExclusionProcess)) { if ($x) { Remove-MpPreference -ExclusionProcess $x } }
  foreach ($x in @($p.ExclusionExtension)) { if ($x) { Remove-MpPreference -ExclusionExtension $x } }
  Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false `
    -DisableIOAVProtection $false -DisableScriptScanning $false
  Start-Sleep -Seconds 5
}
Get-MpComputerStatus | Format-List AMRunningMode, AMServiceEnabled, AntivirusEnabled,
  RealTimeProtectionEnabled, OnAccessProtectionEnabled, BehaviorMonitorEnabled, IoavProtectionEnabled,
  IsTamperProtected, AMProductVersion
Get-MpPreference | Format-List DisableRealtimeMonitoring, ExclusionPath, ExclusionProcess,
  ExclusionExtension, ScanAvgCPULoadFactor, RealTimeScanDirection, PerformanceModeStatus

"== Is the work directory scanned? (EICAR test string, $Work)"
# The EICAR string is the standard harmless antivirus test file. If real-time protection scans the
# work directory, writing it fails or the file disappears.
New-Item -ItemType Directory -Force $Work | Out-Null
# Assembled from halves so this script itself never contains the test string.
$eicar = 'X5O!P%@AP[4\PZX54(P^)7CC)7}$EICAR' + '-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*'
$f = Join-Path $Work "eicar-probe.txt"
try {
  [IO.File]::WriteAllText($f, $eicar)
  Start-Sleep -Seconds 5
  if (Test-Path $f) {
    try { $null = [IO.File]::ReadAllText($f); "eicar: still readable after 5 s -> work directory NOT scanned" }
    catch { "eicar: read blocked -> work directory scanned ($($_.Exception.Message))" }
  } else { "eicar: removed -> work directory scanned" }
} catch { "eicar: write blocked -> work directory scanned ($($_.Exception.Message))" }
Remove-Item -Force $f -ErrorAction SilentlyContinue
