# Creates scratch volumes on VHDX files (second NTFS volume, ReFS, Dev Drive, exFAT, FAT32) and an
# SMB share of a local directory, and writes the Probe.java arguments for them to $ArgsFile.
param([string]$Root, [string]$ArgsFile)
$ErrorActionPreference = "Continue"
New-Item -ItemType Directory -Force $Root | Out-Null
$probeArgs = @()

function New-ScratchVolume([string]$Name, [string]$Letter, [int]$SizeMB, [string]$Fs) {
  $vhd = Join-Path $Root "$Name.vhdx"
  $format = if ($Fs -eq "devdrive") { "" } else { "format fs=$Fs quick label=$Name" }
  $script = @"
create vdisk file="$vhd" maximum=$SizeMB type=expandable
select vdisk file="$vhd"
attach vdisk
create partition primary
$format
assign letter=$Letter
"@
  $dp = Join-Path $Root "$Name.diskpart.txt"
  Set-Content -Path $dp -Value $script -Encoding ascii
  diskpart /s $dp | Select-String -Pattern "error|succe|DiskPart" | ForEach-Object { "  [$Name] $_" }
  if ($Fs -eq "devdrive") {
    try {
      Format-Volume -DriveLetter $Letter -FileSystem ReFS -DevDrive -NewFileSystemLabel $Name -Confirm:$false -Force -ErrorAction Stop | Out-Null
      "  [$Name] Format-Volume -DevDrive succeeded"
      fsutil devdrv query "$($Letter):"
    } catch {
      "  [$Name] Format-Volume -DevDrive failed: $($_.Exception.Message)"
      return $null
    }
  }
  $v = Get-Volume -DriveLetter $Letter -ErrorAction SilentlyContinue
  if (-not $v) { "  [$Name] no volume"; return $null }
  "  [$Name] $($Letter): $($v.FileSystem) $([math]::Round($v.Size / 1GB, 1)) GB"
  return "$($Letter):\p"
}

foreach ($s in @(
    @{ n = "ntfs2"; l = "V"; mb = 2048; fs = "ntfs" },
    @{ n = "refs"; l = "R"; mb = 4096; fs = "refs" },
    # Dev Drive needs at least 50 GB; the VHDX is dynamically sized, so this costs no real space.
    @{ n = "devdrive"; l = "X"; mb = 52000; fs = "devdrive" },
    @{ n = "exfat"; l = "E"; mb = 1024; fs = "exfat" },
    @{ n = "fat32"; l = "F"; mb = 1024; fs = "fat32" })) {
  $out = @(New-ScratchVolume $s.n $s.l $s.mb $s.fs)
  $out | Where-Object { $_ -notlike "?:\p" }
  $path = $out | Where-Object { $_ -like "?:\p" } | Select-Object -Last 1
  if ($path) { $probeArgs += "$($s.n)=$path" }
}

# SMB: share a local directory on the work volume and use it through \\localhost.
$smbDir = Join-Path $Root "smbroot"
New-Item -ItemType Directory -Force $smbDir | Out-Null
try {
  New-SmbShare -Name bench33406 -Path $smbDir -FullAccess "Everyone" -ErrorAction Stop | Out-Null
  "  [smb] shared $smbDir as \\localhost\bench33406"
  $probeArgs += "smb=\\localhost\bench33406\p"
} catch { "  [smb] New-SmbShare failed: $($_.Exception.Message)" }

Set-Content -Path $ArgsFile -Value ($probeArgs -join "`n") -Encoding ascii
"probe args: $($probeArgs -join ' ')"
