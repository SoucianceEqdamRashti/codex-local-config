#requires -Version 7.4
param([Parameter(Mandatory)][string]$ProjectRoot,[Parameter(Mandatory)][string]$Path,[string[]]$RequiredInputs=@(),[switch]$RequireReady,[switch]$StructureOnly)
. "$PSScriptRoot/Common.ps1"
$r = Read-Record $Path 'agent-handover.schema.json'
Assert-Hashes $r.inputs $ProjectRoot (@('coverage-policy.yaml') + $RequiredInputs)
Assert-Hashes $r.outputs $ProjectRoot @()
foreach ($e in $r.evidencePaths) {
    if (-not $r.inputs.Contains($e)) { throw 'Evidence path not hashed' }
}
if ($StructureOnly) {
    if ($RequireReady) { throw 'StructureOnly cannot establish official readiness' }
    [pscustomobject]@{ Status='unassessed'; DeclaredStatus=$r.status; StructuralAndFreshnessChecks='passed'; OfficialPolicyAcceptance='unassessed' }
    return
}
$p = Read-Policy $ProjectRoot
if ($RequireReady -and $r.status -cne 'ready') { throw 'Handover not ready' }
if ($r.status -ceq 'ready' -and ($r.blockers.Count -or $p.approval.status -cne 'approved')) { throw 'Blocked or unapproved handover' }
foreach ($e in $r.evidencePaths) {
    & "$PSScriptRoot/Test-VerificationEvidence.ps1" -ProjectRoot $ProjectRoot -Path (Resolve-Artifact $ProjectRoot $e) -RequirePassed:($r.status -ceq 'ready')
}
[pscustomobject]@{ Status=$r.status; StructuralAndFreshnessChecks='passed' }
