#requires -Version 7.4
param([Parameter(Mandatory)][string]$ProjectRoot,[Parameter(Mandatory)][string]$BundlePath,[Parameter(Mandatory)][string]$EvidencePath)
. "$PSScriptRoot/../../verification-governance/scripts/Common.ps1"
$bundleFile = Resolve-Artifact $ProjectRoot $BundlePath
$design = & "$PSScriptRoot/Test-Replay.ps1" -ProjectRoot $ProjectRoot -Bundle $bundleFile
$bundle = Get-Content -LiteralPath $bundleFile -Raw | ConvertFrom-Json -AsHashtable
$raw = Get-Content -LiteralPath (Resolve-Artifact $ProjectRoot $EvidencePath) -Raw
if (-not (Test-Json -Json $raw -SchemaFile "$PSScriptRoot/../schemas/replay-evidence.schema.json")) { throw 'Invalid replay evidence' }
$e = ConvertFrom-Json -InputObject $raw -AsHashtable
if ($e.obligationId -cne $design.obligation.id -or $e.traceId -cne $design.traceId) { throw 'Replay evidence ID mismatch' }
$required = @($BundlePath,'coverage-policy.yaml') + @($bundle.inputs.Keys)
Assert-Hashes $e.inputs $ProjectRoot ($required + $e.governanceEvidence)
$record = & "$PSScriptRoot/../../verification-governance/scripts/Test-VerificationEvidence.ps1" -ProjectRoot $ProjectRoot `
    -Path (Resolve-Artifact $ProjectRoot $e.governanceEvidence) -RequiredInputs $required -RequirePassed:($e.status -ceq 'passed')
if ($e.status -ceq 'passed' -and ($design.illustrative -or $design.status -cne 'ready-for-test-design' -or
    -not $e.actualSchedule.Count -or -not $e.observations.Count -or $e.seed -ne $bundle.seed)) {
    throw 'Incomplete passing replay evidence'
}
@{status=$e.status;governanceStatus=$record.Status;obligationId=$e.obligationId}
