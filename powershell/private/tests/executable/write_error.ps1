[CmdletBinding()]
param()

$PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new('oops', 'Oops', 'NotSpecified', $null))
