#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$MutationReport
)
$skills = "$PSScriptRoot/../.."
. "$skills/verification-governance/scripts/Common.ps1"
$file = Resolve-Artifact $ProjectRoot $MutationReport
$json = Get-Content -LiteralPath $file -Raw
if (-not (Test-Json -Json $json -SchemaFile "$skills/model-mutation-testing/schemas/mutation-report.schema.json")) {
    throw 'Invalid mutation campaign.'
}
$report = ConvertFrom-Json -InputObject $json -AsHashtable
Assert-Hashes $report.inputs $ProjectRoot @('coverage-policy.yaml')
Assert-Hashes $report.artifacts $ProjectRoot @($report.baseline.resultPath)
if (-not $report.originalPreserved -or $report.baseline.outcome -cne 'passed') {
    throw 'Regression targets require an isolated passing baseline.'
}
$targets = @(foreach ($mutation in $report.mutations) {
    if ($mutation.status -cne 'detected') { continue }
    if (-not $mutation.resultPath -or -not $mutation.counterexample -or -not $mutation.obligation.requirementIds.Count) {
        throw "Detected mutation lacks traceable evidence: $($mutation.id)"
    }
    foreach ($path in @($mutation.resultPath,$mutation.counterexample)) {
        if (-not $report.artifacts.Contains($path)) { throw "Mutation evidence lacks artifact hash: $path" }
    }
    [ordered]@{
        id="COUNTEREXAMPLE-$($mutation.id)"
        kind='counterexample'
        requirements=@($mutation.obligation.requirementIds)
        source=$MutationReport
    }
})
[pscustomobject]@{
    Targets=$targets
    Inputs=@{ $MutationReport = Get-Hash $ProjectRoot $MutationReport }
}
