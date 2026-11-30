#requires -Version 7.4
param([Parameter(Mandatory)][string]$ProjectRoot,[switch]$RequireApproved)
. "$PSScriptRoot/Common.ps1"
$p = Read-Policy $ProjectRoot
if ($RequireApproved -and $p.approval.status -cne 'approved') { throw 'Policy approval required' }
[pscustomobject]@{ Status = $(if ($p.approval.status -ceq 'approved') {'approved'} else {'pending'}); Sha256 = (Get-Hash $ProjectRoot 'coverage-policy.yaml') }
