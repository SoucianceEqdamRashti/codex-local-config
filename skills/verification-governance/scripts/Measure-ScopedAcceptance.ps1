#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$RequirementsPath,
    [Parameter(Mandatory)]$ContextInputs,
    [Parameter(Mandatory)]$EvidenceByRequirement
)
. "$PSScriptRoot/Common.ps1"
& "$PSScriptRoot/Test-FeatureContext.ps1" -ProjectRoot $ProjectRoot -RequirementsPath $RequirementsPath -Inputs $ContextInputs
if ($RequirementsPath -cnotmatch '^engineering/features/[^/]+/resolved/requirements\.json$') {
    throw 'Scoped acceptance requires a resolved feature requirements view'
}
$contextPath = $RequirementsPath -replace 'requirements\.json$','feature-context.json'
$context = Get-Content -LiteralPath (Resolve-Artifact $ProjectRoot $contextPath) -Raw | ConvertFrom-Json -AsHashtable
if ($context.schemaVersion -ne 2) { throw 'Regenerate schema v2 feature context before measuring scoped acceptance' }
foreach ($id in $EvidenceByRequirement.Keys) {
    if (!$context.requirementOwners.Contains($id)) { throw "Evidence refers to unknown requirement: $id" }
}
$policyBlocker = $null
try { $null = & "$PSScriptRoot/Test-CoveragePolicy.ps1" -ProjectRoot $ProjectRoot -RequireApproved }
catch { $policyBlocker = $_.Exception.Message }
$decisions = foreach ($id in $context.requirementOwners.Keys | Sort-Object) {
    $responsibility = $context.requirementResponsibilities[$id]
    $scope = $responsibility.scope
    $ownerPath = $context.requirementOwners[$id]
    $status = 'pending'
    $detail = 'No evidence provided'
    $path = $EvidenceByRequirement[$id]
    if ($path) {
        try {
            $record = Read-Record (Resolve-Artifact $ProjectRoot $path) 'verification-evidence.schema.json'
            $required = @('coverage-policy.yaml',$ownerPath)
            if ($scope -eq 'consumer') {
                $required += @($context.inputs.Keys) + @($contextPath,$RequirementsPath)
            }
            Assert-Hashes $record.inputs $ProjectRoot $required
            $gate = @($record.gates | Where-Object id -CEQ $id)
            if ($gate.Count -ne 1) { throw 'The evidence must carry exactly one gate for the requirement' }
            $status = $gate[0].status
            if ($status -eq 'not-applicable') { throw 'An applicable requirement cannot be marked not applicable' }
            $detail = $gate[0].reason
            if ($status -eq 'passed') {
                if ($record.status -ne 'passed') { throw "Evidence record status is $($record.status)" }
                if ($policyBlocker) { $status = 'blocked'; $detail = $policyBlocker }
                else {
                    $null = & "$PSScriptRoot/Test-VerificationEvidence.ps1" -ProjectRoot $ProjectRoot -Path (Resolve-Artifact $ProjectRoot $path) -RequiredInputs $required -RequirePassed
                }
            }
        } catch { $status='blocked'; $detail=$_.Exception.Message }
    }
    [pscustomobject]@{ id=$id; scope=$scope; owner=$ownerPath; status=$status; detail=$detail; evidence=$path }
}
function Measure-Scope($Records) {
    $states = @($Records | ForEach-Object status)
    if ($states -contains 'failed') { return 'failed' }
    if ($policyBlocker -or $states -contains 'blocked') { return 'blocked' }
    if ($states -contains 'pending') { return 'pending' }
    if ($states.Count -eq 0) { return 'not-applicable' }
    return 'passed'
}
[pscustomobject]@{
    featureId=$context.featureId
    featureRequirementsAcceptance=(Measure-Scope @($decisions | Where-Object scope -eq 'consumer'))
    dependencyRequirementsAcceptance=(Measure-Scope @($decisions | Where-Object scope -eq 'owner'))
    releaseRequirementsAcceptance=(Measure-Scope @($decisions))
    policyBlocker=$policyBlocker
    requirements=@($decisions)
}
