# Runs a script as a new standard user, who may not create symlinks.
param([string]$Script)
$ErrorActionPreference = 'Stop'
$key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
if (Test-Path $key) { Set-ItemProperty -Path $key -Name AllowDevelopmentWithoutDevLicense -Value 0 }
$password = ConvertTo-SecureString ('Aa1!' + [guid]::NewGuid()) -AsPlainText -Force
if (Get-LocalUser plain -ErrorAction Ignore) { Set-LocalUser plain -Password $password }
else { New-LocalUser plain -Password $password | Out-Null; Add-LocalGroupMember -Group Users -Member plain }
icacls C:\w /grant 'plain:(OI)(CI)F' /T /Q | Out-Null
$credential = [pscredential]::new("$env:COMPUTERNAME\plain", $password)
$log = "C:\w\$([guid]::NewGuid()).log"
$p = Start-Process pwsh -Credential $credential -LoadUserProfile -WorkingDirectory C:\w -PassThru -ArgumentList '-NoProfile', '-Command', "& '$Script' *> '$log'; exit `$LASTEXITCODE"
$null = $p.Handle
$p.WaitForExit()
Get-Content $log
"exit code as the standard user: $($p.ExitCode)"
exit $p.ExitCode
