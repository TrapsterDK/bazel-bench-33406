# Tests that need symlinks, run by a Windows user who may not create them. Go only, no Bazel.
set -eu
# The workflow turns off path conversion, so go and git need Windows paths.
patches=$(cygpath -m "$PWD/../bench/bazel-review")
work=C:/pub
mkdir -p $work
cat > $work/setup.ps1 <<'PS'
$ErrorActionPreference = 'Stop'
$key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
if (Test-Path $key) { Set-ItemProperty $key AllowDevelopmentWithoutDevLicense 0 -Type DWord }
$password = ConvertTo-SecureString ([guid]::NewGuid().ToString() + 'aA1!') -AsPlainText -Force
New-LocalUser plain -Password $password | Out-Null
Add-LocalGroupMember -SID S-1-5-32-545 -Member plain -ErrorAction SilentlyContinue
icacls C:\pub /grant '*S-1-1-0:(OI)(CI)F' | Out-Null
Start-Service seclogon
$credential = New-Object System.Management.Automation.PSCredential('plain', $password)
$credential | Export-Clixml C:\pub\credential.xml
PS
cat > $work/run.ps1 <<'PS'
$ErrorActionPreference = 'Stop'
$credential = Import-Clixml C:\pub\credential.xml
$process = Start-Process C:\pub\tests.cmd -Credential $credential -WorkingDirectory C:\pub -Wait -PassThru
exit $process.ExitCode
PS
cat > $work/tests.cmd <<'CMD'
@echo off
set TEMP=C:\pub\tmp
set TMP=C:\pub\tmp
set failed=0
cd /d C:\pub
C:\pub\walk.test.exe -test.v -test.run "^TestFollow$" > walk.log 2>&1 || set failed=1
C:\pub\fetch_repo.test.exe -test.v -test.run "^TestCopyTreeSymlinks$" > fetch_repo.log 2>&1 || set failed=1
exit /b %failed%
CMD
build() {
  rm -rf $work/tmp $work/*.log $work/*.exe
  mkdir $work/tmp
  (cd v2 && go test -c -o $work/walk.test.exe ./walk)
  go test -c -o $work/fetch_repo.test.exe ./cmd/fetch_repo
  ls $work/walk.test.exe $work/fetch_repo.test.exe
}
as_plain_user() {
  code=0
  powershell -NoProfile -ExecutionPolicy Bypass -File 'C:\pub\run.ps1' || code=$?
  cat $work/*.log
  [ "$(cat $work/*.log | grep -c '^=== RUN')" = 2 ] || { echo "ERROR: the two tests did not run"; exit 1; }
}
powershell -NoProfile -ExecutionPolicy Bypass -File 'C:\pub\setup.ps1'

build
as_plain_user
[ "$code" = 1 ] || { echo "ERROR: exit code $code without the fix, not 1"; exit 1; }
[ "$(cat $work/*.log | tr -d '\r' | grep -c '^--- FAIL')" = 2 ] || { echo "ERROR: one of the tests passes"; exit 1; }
[ "$(cat $work/*.log | grep -c 'privilege is not held')" = 2 ] || { echo "ERROR: failed for another reason"; exit 1; }
echo "RESULT base: both tests fail for a user who may not create symlinks"

git apply "$patches/gazelle-no-symlinks.patch"
build
as_plain_user
[ "$code" = 0 ] || { echo "ERROR: exit code $code with the fix"; exit 1; }
[ "$(cat $work/*.log | tr -d '\r' | grep -c '^--- SKIP')" = 2 ] || { echo "ERROR: a test is not skipped"; exit 1; }
[ -z "$(ls $work/tmp | grep gazelle_test || true)" ] || { echo "ERROR: CreateFiles leaves its directory"; exit 1; }
echo "RESULT fix: both tests are skipped"

# The runner itself is an administrator, so it still runs them.
(cd v2 && go test -v -run '^TestFollow$' ./walk) | tee own.log
grep -q -- '--- PASS: TestFollow' own.log || { echo "ERROR: skipped for a user who may create symlinks"; exit 1; }
echo "RESULT fix: TestFollow still runs for an administrator"
