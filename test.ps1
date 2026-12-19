$env:USERPROFILE = 'C:\Users\plain'; $env:HOME = $env:USERPROFILE
$env:TEMP = 'C:\w\tmp'; $env:TMP = $env:TEMP
$env:LOCALAPPDATA = "$env:USERPROFILE\AppData\Local"; $env:APPDATA = "$env:USERPROFILE\AppData\Roaming"
$env:BAZEL_SH = 'C:\Program Files\Git\bin\bash.exe'
$env:MSYS2_ARG_CONV_EXCL = '*'
$null = New-Item -ItemType Directory -Force $env:TEMP
whoami
whoami /priv
Set-Content C:\w\tmp\target.txt x
Remove-Item C:\w\tmp\probe, C:\w\tmp\probe2 -ErrorAction Ignore
cmd /c mklink C:\w\tmp\probe C:\w\tmp\target.txt
$mklink = $LASTEXITCODE
try { $null = [IO.File]::CreateSymbolicLink('C:\w\tmp\probe2', 'C:\w\tmp\target.txt'); 'created a symlink'; exit 99 } catch { "creating a symlink fails: $_" }
if ($mklink -eq 0) { 'mklink created a symlink'; exit 99 }
$b = @('--nohome_rc', '--output_user_root=C:/w/b')
$o = @('--lockfile_mode=off', '--repo_contents_cache=', '--curses=no', '--show_progress_rate_limit=30')
$failed = 0
foreach ($sdk in 'pkg', 'tar') {
  Set-Location "C:\w\$sdk"
  "=== SDK from the $sdk : bazel test"
  C:\w\bazel.exe @b test @o --enable_runfiles --keep_going --test_output=all //tests/macos_sdk/...
  "=== SDK from the $sdk : bazel test: exit code $LASTEXITCODE"; $failed += $LASTEXITCODE
  foreach ($kind in 'pkg', 'tar') {
    $ob = C:\w\bazel.exe @b info output_base 2>$null
    Get-ChildItem "$ob\external\+macos_sdk_test_archives+macos_sdk_test_$kind\sysroot\usr\include" | ForEach-Object {
      "extracted from the small ${kind}: " + (($_.Name.ToCharArray() | ForEach-Object { if ([int]$_ -gt 126) { '<U+{0:X4}>' -f [int]$_ } else { $_ } }) -join '') + " size $($_.Length)" }
    # The name is compared here, as bash and the runfiles can't pass it on.
    $dir = "$ob\external\+macos_sdk_test_archives+macos_sdk_test_$kind\sysroot\usr\include"; $e = [char]0xE9
    $names = @((Get-ChildItem $dir | Where-Object { $_.Name -match '[^ -~]' }).Name | Sort-Object)
    $same = ($names -join '|') -ceq "file $e.h|link $e.h" -and (Get-Item "$dir\file $e.h").Length -gt 0 -and
      (Get-FileHash "$dir\file $e.h").Hash -eq (Get-FileHash "$dir\link $e.h").Hash
    "non-ASCII names from the small ${kind}: $(if ($same) { 'PASSED' } else { 'FAILED' })"
    if (!$same) { $failed += 1 }
  }
  C:\w\bazel.exe @b build @o '--platforms=@llvm//platforms:macos_aarch64' //proof:main
  "=== SDK from the $sdk : cross build: exit code $LASTEXITCODE"; $failed += $LASTEXITCODE
  & 'C:\Program Files\Git\usr\bin\file.exe' (C:\w\bazel.exe @b cquery @o '--platforms=@llvm//platforms:macos_aarch64' --output=files //proof:main 2>$null)
  C:\w\bazel.exe @b shutdown
}
exit [Math]::Min($failed, 1)
