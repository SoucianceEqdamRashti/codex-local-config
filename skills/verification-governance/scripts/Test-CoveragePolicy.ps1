#requires -Version 7.4
param([Parameter(Mandatory)][string]$ProjectRoot,[switch]$RequireApproved,[switch]$DiagnosticJson)
. "$PSScriptRoot/Common.ps1"
try {
    $p = Read-Policy $ProjectRoot
    if ($RequireApproved -and $p.approval.status -cne 'approved') {
        Throw-GovernanceDiagnostic POLICY_APPROVAL_REQUIRED 'Policy approval required' 'coverage-policy.yaml' @{status=$p.approval.status} 'Obtain explicit approval before official acceptance.'
    }
} catch {
    $diagnostic = Get-GovernanceDiagnostic $_
    if ($DiagnosticJson -and $diagnostic) { ConvertTo-Json -InputObject $diagnostic -Depth 12 -Compress }
    throw
}
[pscustomobject]@{ Status = $(if ($p.approval.status -ceq 'approved') {'approved'} else {'pending'}); Sha256 = (Get-Hash $ProjectRoot 'coverage-policy.yaml') }
