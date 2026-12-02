#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$EvidencePath,
    [Parameter(Mandatory)][string]$ScopeArtifact,
    [Parameter(Mandatory)][string]$ExpectedPhase,
    [Parameter(Mandatory)][string[]]$RequiredInputs,
    [Parameter(Mandatory)][string[]]$RequiredGates,
    [Parameter(Mandatory)]$ExpectedToolVersions,
    [string]$EnvironmentArtifact
)
. "$PSScriptRoot/Common.ps1"
$path = Resolve-Artifact $ProjectRoot $EvidencePath
$record = Read-Record $path 'verification-evidence.schema.json'
if ($record.phase -cne $ExpectedPhase) { throw 'Evidence phase differs from requested reuse scope' }
if (!$RequiredInputs.Count -or !$RequiredGates.Count -or !$ExpectedToolVersions.Count) {
    throw 'Reuse requires declared source inputs, required gates and tool versions'
}
$pins = @($ScopeArtifact) + $RequiredInputs
if ($EnvironmentArtifact) { $pins += $EnvironmentArtifact }
$null = & "$PSScriptRoot/Test-VerificationEvidence.ps1" -ProjectRoot $ProjectRoot -Path $path -RequiredInputs $pins -RequirePassed
foreach ($gate in $RequiredGates) {
    if (!@($record.gates | Where-Object { $_.id -ceq $gate -and $_.status -ceq 'passed' }).Count) {
        throw "Reuse evidence lacks passing gate: $gate"
    }
}
foreach ($tool in $ExpectedToolVersions.Keys) {
    if (!$record.toolVersions.Contains($tool) -or $record.toolVersions[$tool] -cne $ExpectedToolVersions[$tool]) {
        throw "Reuse tool version differs: $tool"
    }
}
[pscustomobject]@{
    status='eligible'
    producer=$record.producer
    phase=$record.phase
    evidencePath=$EvidencePath
    evidenceSha256=(Get-Hash $ProjectRoot $EvidencePath)
    scopeArtifact=$ScopeArtifact
    inputs=$record.inputs
}
