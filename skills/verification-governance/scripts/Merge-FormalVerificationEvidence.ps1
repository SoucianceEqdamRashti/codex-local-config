#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$Manifest,
    [Parameter(Mandatory)][string]$CheckerEvidence,
    [string]$MutationReport,
    [string]$DispositionEvidence, [string]$ModelInventory, [switch]$ExportMutationPhase
)
. "$PSScriptRoot/Common.ps1"
$skills = "$PSScriptRoot/../.."
$manifestFile = Resolve-Artifact $ProjectRoot $Manifest
$null = & "$skills/literate-specification/scripts/Test-LiterateModel.ps1" -ProjectRoot $ProjectRoot -Manifest $manifestFile -InputsOnly
$model = Get-Content -LiteralPath $manifestFile -Raw | ConvertFrom-Json -AsHashtable
if ($model.illustrative) { throw 'Illustrative models cannot claim formal compliance.' }
$policy = Read-Policy $ProjectRoot
$required = @($Manifest) + @($model.inputs.Keys) + @($model.generated | ForEach-Object { "$($model.outputRoot)/$($_.path)" })

function Read-CurrentEvidence($Path, [switch]$RequirePassed, [string[]]$Dependencies=$required) {
    $file = Resolve-Artifact $ProjectRoot $Path
    $null = & "$PSScriptRoot/Test-VerificationEvidence.ps1" -ProjectRoot $ProjectRoot -Path $file -RequiredInputs $Dependencies -RequirePassed:$RequirePassed
    Read-Record $file 'verification-evidence.schema.json'
}
$checker = Read-CurrentEvidence $CheckerEvidence
if ($checker.phase -cne 'formal-verification' -or $checker.status -cin @('failed','blocked')) {
    throw 'Wrong phase or nonpassing checker evidence.'
}
if (@($checker.gates | Where-Object id -CEQ 'aggregate-formal-verification').Count) {
    throw 'Supply evidence from an individual checker.'
}
if (-not $checker.commands.Count -or -not $checker.toolVersions.Count) { throw 'Missing checker execution evidence.' }

$inputs = [ordered]@{}
function Add-Inputs($Path, $Hashes) {
    $inputs[$Path] = Get-Hash $ProjectRoot $Path
    foreach ($key in $Hashes.Keys) {
        if ($inputs.Contains($key) -and $inputs[$key] -cne $Hashes[$key]) { throw "Inconsistent evidence hash: $key" }
        $inputs[$key] = $Hashes[$key]
    }
}
Add-Inputs $CheckerEvidence $checker.inputs
$rules = $policy.formalVerification
$checks = [ordered]@{}
if ($rules.requireModelTypeCheckingWhenSupported) { $checks['typecheck'] = $checker }
if ($rules.requireModelChecking) { $checks['model-check'] = $checker }
foreach ($property in $model.properties) {
    if (($property.kind -ceq 'invariant' -and $rules.allApplicableInvariantsMustPass) -or
        ($property.kind -ceq 'temporal' -and $rules.allApplicableTemporalPropertiesMustPass)) {
        $gateId = "$($property.kind)-$($property.id)"
        $expected = if ($model.language -ceq 'tla') { "TLC checked $($property.symbol)." } else { "Quint $($model.verification.backend) checked $($property.symbol)." }
        if (@($checker.gates | Where-Object { $_.id -ceq $gateId -and $_.reason -ceq $expected }).Count -ne 1) {
            throw "Checker result does not bind property ID to its manifest symbol: $gateId"
        }
        $checks[$gateId] = $checker
    }
}
$mutationGates = [Collections.Generic.List[object]]::new()
$reviewInputs = @($required) + @($CheckerEvidence)
if ($rules.requireCriticalModelMutationsDetected -or $rules.requireModelMutationBaselineIsolation -or $rules.requireSurvivingModelMutationClassification) {
    if (-not $MutationReport) { throw 'Missing model mutation campaign.' }
    $path = Resolve-Artifact $ProjectRoot $MutationReport
    $json = Get-Content -LiteralPath $path -Raw
    if (-not (Test-Json -Json $json -SchemaFile "$skills/model-mutation-testing/schemas/mutation-report.schema.json")) { throw 'Invalid mutation campaign.' }
    $campaign = ConvertFrom-Json -InputObject $json -AsHashtable
    Assert-Hashes $campaign.inputs $ProjectRoot $required
    Assert-Hashes $campaign.artifacts $ProjectRoot @($campaign.baseline.resultPath)
    if (-not $campaign.originalPreserved -or $campaign.baseline.outcome -cne 'passed' -or $campaign.obligationStatus -cne 'passed') {
        throw 'Model mutation campaign did not establish passing obligations and an isolated baseline.'
    }
    foreach ($mutation in $campaign.mutations) {
        $disposition = $mutation.obligation['disposition']
        if ($mutation.status -cnotin @('detected','equivalent','surviving') -and
            -not ($mutation.status -ceq 'unexecuted' -and $disposition -ceq 'exclude')) {
            throw "Mutation classification is incomplete: $($mutation.id)"
        }
        if ($mutation.status -ceq 'equivalent' -or $disposition -ceq 'exclude') {
            $review = $mutation.obligation['review']
            if (-not $review -or -not $review.evidence -or -not $campaign.inputs.Contains($review.evidence)) {
                throw "Mutation classification lacks hashed review evidence: $($mutation.id)"
            }
        }
        if ($mutation.status -ceq 'detected') {
            if (-not $mutation.resultPath -or -not $mutation.counterexample) { throw "Detected mutation lacks evidence: $($mutation.id)" }
            Assert-Hashes $campaign.artifacts $ProjectRoot @($mutation.resultPath,$mutation.counterexample)
        }
        if ($rules.requireCriticalModelMutationsDetected -and $mutation.obligation.critical -and $mutation.status -cnotin @('detected','equivalent')) {
            throw "Critical mutation is unresolved: $($mutation.id)"
        }
    }
    Add-Inputs $MutationReport $campaign.inputs
    Add-Inputs $MutationReport $campaign.artifacts
    $reviewInputs += $MutationReport
    if ($rules.requireCriticalModelMutationsDetected) { $mutationGates.Add(@{id='mutation';status='passed';reason="Current campaign: $MutationReport"}) }
    if ($rules.requireModelMutationBaselineIsolation) { $mutationGates.Add(@{id='mutation-baseline';status='passed';reason="Isolated campaign: $MutationReport"}) }
}
$reviewGates = @()
if ($rules.requireDeadlockAssessment) {
    if (@($checker.gates | Where-Object { $_.id -ceq 'deadlock' -and $_.status -ceq 'passed' }).Count -eq 1) { $checks['deadlock'] = $checker }
    else { $reviewGates += 'deadlock' }
}
if ($rules.requireCounterexampleDisposition) { $reviewGates += 'counterexamples' }
if ($rules.requireSurvivingModelMutationClassification) { $reviewGates += 'mutation-survivors' }
if ($reviewGates.Count) {
    if (-not $DispositionEvidence) { throw "Missing reviewed disposition for: $($reviewGates -join ', ')" }
    $review = Read-CurrentEvidence $DispositionEvidence -RequirePassed -Dependencies $reviewInputs
    if ($review.phase -cne 'formal-verification') { throw 'Wrong disposition evidence phase.' }
    Add-Inputs $DispositionEvidence $review.inputs
    foreach ($id in $reviewGates) { $checks[$id] = $review }
}
$gates = @(foreach ($id in $checks.Keys) {
    $entry = @($checks[$id].gates | Where-Object id -CEQ $id)
    if ($entry.Count -ne 1 -or $entry[0].status -cne 'passed') { throw "Missing or unpassed mandatory gate: $id" }
    $entry[0]
}) + @($mutationGates)
if ($policy.approval.status -cne 'approved') { throw 'Formal compliance requires approved policy.' }
foreach ($command in $checker.commands) {
    if ($command.exitCode -ne 0 -or -not $checker.inputs.Contains($command.logPath)) { throw 'Checker lacks successful command/log evidence.' }
}
$gates += @{id='aggregate-formal-verification';status='passed';reason='Validated current checker, campaign and reviewed dispositions for the mandatory gate set.'}
if ($ModelInventory) {
    $inventoryPath = Resolve-Artifact $ProjectRoot $ModelInventory
    $expected = & "$skills/model-based-test-design/scripts/Export-ModelInventory.ps1" -ProjectRoot $ProjectRoot -Manifest $Manifest
    $actual = Get-Content -LiteralPath $inventoryPath -Raw
    if ($expected.Trim() -cne $actual.Trim()) { throw 'Model inventory differs from the deterministic manifest adapter output.' }
    $inputs[$ModelInventory] = Get-Hash $ProjectRoot $ModelInventory
}
$phase = 'formal-verification'
if ($ExportMutationPhase) {
    if (-not $MutationReport -or -not $mutationGates.Count) { throw 'No mandatory mutation campaign to export.' }
    $phase = 'formal-mutation'
    $gates = @($gates | Where-Object { $_.id -cin @('mutation','mutation-baseline','mutation-survivors') })
}
Assert-Hashes $inputs $ProjectRoot $required
ConvertTo-Json -Depth 50 -InputObject ([ordered]@{
    schemaVersion=1; producer='verification-governance'; phase=$phase; status='passed'
    inputs=$inputs; commands=$checker.commands; toolVersions=$checker.toolVersions; gates=$gates
    assumptions=$checker.assumptions; limitations=$checker.limitations; blockers=@()
})
