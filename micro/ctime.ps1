# Does creating or deleting a hard link, or clearing the read-only bit through one, change the
# file's ChangeTime? Bazel uses ChangeTime (WindowsFileOperations.getLastChangeTimeNanos) in the
# FileContentsProxy that decides whether a source file changed between builds.
param([string]$Dir)
$ErrorActionPreference = "Stop"
Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class ChangeTimeProbe {
  [StructLayout(LayoutKind.Sequential)]
  public struct FILE_BASIC_INFO {
    public long CreationTime, LastAccessTime, LastWriteTime, ChangeTime;
    public uint FileAttributes;
    public uint Padding;
  }
  [DllImport("kernel32.dll", SetLastError = true)]
  static extern bool GetFileInformationByHandleEx(SafeFileHandle h, int cls, out FILE_BASIC_INFO info, int size);
  public static FILE_BASIC_INFO Get(string p) {
    using (var fs = new FileStream(p, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) {
      FILE_BASIC_INFO i;
      if (!GetFileInformationByHandleEx(fs.SafeFileHandle, 0, out i, Marshal.SizeOf(typeof(FILE_BASIC_INFO))))
        throw new System.ComponentModel.Win32Exception();
      return i;
    }
  }
}
"@
New-Item -ItemType Directory -Force $Dir | Out-Null
$f = Join-Path $Dir "ctime-src.txt"
$l = Join-Path $Dir "ctime-link.txt"
Remove-Item -Force $f, $l -ErrorAction SilentlyContinue
Set-Content -Path $f -Value "x"
function Step([string]$what, [scriptblock]$action) {
  Start-Sleep -Milliseconds 200
  $before = [ChangeTimeProbe]::Get($f)
  & $action
  Start-Sleep -Milliseconds 200
  $after = [ChangeTimeProbe]::Get($f)
  "ctime`t$what`tChangeTime changed=$($after.ChangeTime -ne $before.ChangeTime)`tLastWriteTime changed=$($after.LastWriteTime -ne $before.LastWriteTime)"
}
Step "create hard link" { New-Item -ItemType HardLink -Path $l -Target $f | Out-Null }
Step "read source through link" { $null = Get-Content $l }
Step "copy source (Files.copy reads it)" { Copy-Item $f (Join-Path $Dir "ctime-copy.txt") }
Step "set read-only through link" { Set-ItemProperty $l -Name IsReadOnly -Value $true }
Step "clear read-only through link" { Set-ItemProperty $l -Name IsReadOnly -Value $false }
Step "delete hard link" { Remove-Item -Force $l }
