#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$RequirementsPath,
    [Parameter(Mandatory)]$ContextInputs,
    [Parameter(Mandatory)]$EvidenceByRequirement,
    [string]$ObligationPlan,
    [string]$ObligationMapping,
    [string[]]$ObligationReplayBundles=@(),
    [System.Collections.IDictionary]$EvidenceByObligation=@{}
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
    if ($id -cnotin $context.requirementOwners.Keys) { throw "Evidence refers to unknown requirement: $id" }
}
if (($ObligationPlan -and !$ObligationMapping) -or (!$ObligationPlan -and
    ($ObligationMapping -or $ObligationReplayBundles.Count -or $EvidenceByObligation.Count))) {
    throw 'Scoped executed-obligation acceptance requires both the plan and the executable mapping'
}

function Assert-EvidenceResponsibility($Record,[string]$Scope,[string]$FeatureId) {
    if (!$Record.Contains('responsibility') -or $Record.responsibility.scope -cne $Scope -or
        $Record.responsibility.featureId -cne $FeatureId) {
        throw "Evidence responsibility must identify $Scope scope for $FeatureId"
    }
}

function Get-ScopedGate($Record,[string]$Id) {
    $gate = @($Record.gates | Where-Object id -CEQ $Id)
    if ($gate.Count -ne 1) { throw 'The evidence must carry exactly one gate for the applicable ID' }
    if ($gate[0].status -eq 'not-applicable') { throw 'An applicable gate cannot be marked not applicable' }
    if ($gate[0].status -eq 'passed' -and $Record.status -ne 'passed') {
        throw "Evidence record status is $($Record.status)"
    }
    $gate[0]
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
            if ($scope -cne 'consumer' -or $record.Contains('responsibility')) {
                $authority = if ($scope -ceq 'owner') { $responsibility.ownerFeatureId } else { $context.featureId }
                Assert-EvidenceResponsibility $record $scope $authority
            }
            $gate = Get-ScopedGate $record $id
            $status = $gate.status
            $detail = $gate.reason
            if ($status -eq 'passed') {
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
    $states = @($Records | ForEach-Object status | Where-Object { $_ -cne 'not-applicable' })
    if ($states -contains 'failed') { return 'failed' }
    if ($policyBlocker -or $states -contains 'blocked') { return 'blocked' }
    if ($states -contains 'pending') { return 'pending' }
    if ($states.Count -eq 0) { return 'not-applicable' }
    return 'passed'
}
$result = [ordered]@{
    featureId=$context.featureId
    featureRequirementsAcceptance=(Measure-Scope @($decisions | Where-Object scope -eq 'consumer'))
    dependencyRequirementsAcceptance=(Measure-Scope @($decisions | Where-Object scope -eq 'owner'))
    systemRequirementsAcceptance=(Measure-Scope @($decisions | Where-Object scope -eq 'system'))
    releaseRequirementsAcceptance=(Measure-Scope @($decisions))
    policyBlocker=$policyBlocker
    requirements=@($decisions)
}
if ($ObligationPlan) {
    $validated = & "$PSScriptRoot/../../dotnet-test/skills/code-testing/scripts/Test-ObligationMapping.ps1" `
        -ProjectRoot $ProjectRoot -Plan $ObligationPlan -Mapping $ObligationMapping -ReplayBundles $ObligationReplayBundles
    if ($validated.FeatureId -cne $context.featureId -or
        !$validated.Inputs.Contains($RequirementsPath) -or !$validated.Inputs.Contains($contextPath)) {
        throw 'Obligation inventory belongs to a different feature context'
    }
    foreach ($id in $EvidenceByObligation.Keys) {
        if ($id -cnotin $validated.Obligations.id) { throw "Evidence refers to unknown obligation: $id" }
    }
    $hostedInputs = @($RequirementsPath,$contextPath,$ObligationPlan) + @($context.inputs.Keys)
    $records = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $checks = foreach ($obligation in $validated.Obligations) {
        $id = $obligation.id
        $path = $EvidenceByObligation[$id]
        $status = 'pending'
        $detail = 'No evidence provided'
        if ($path) {
            try {
                $key = "$($obligation.scope)/$path"
                if (!$records.ContainsKey($key)) {
                    $file = Resolve-Artifact $ProjectRoot $path
                    $required = if ($obligation.scope -ceq 'consumer') { @($validated.Inputs.Keys) } else { $hostedInputs }
                    $null = & "$PSScriptRoot/Test-VerificationEvidence.ps1" -ProjectRoot $ProjectRoot -Path $file `
                        -RequiredInputs $required
                    $records.Add($key, (Read-Record $file 'verification-evidence.schema.json'))
                }
                $record = $records[$key]
                Assert-EvidenceResponsibility $record $obligation.scope $obligation.authorityFeatureId
                $gate = Get-ScopedGate $record $id
                $status = $gate.status
                $detail = $gate.reason
            } catch { $status='blocked'; $detail=$_.Exception.Message }
        }
        [pscustomobject]@{
            id=$id; scope=$obligation.scope; authorityFeatureId=$obligation.authorityFeatureId
            requirements=$obligation.requirements; status=$status; detail=$detail; evidence=$path
        }
    }
    $threshold = (Read-Policy $ProjectRoot).implementationVerification.executedObligationCoverage
    $coverage = [ordered]@{}
    foreach ($scope in 'consumer','owner','system') {
        $rows = @($checks | Where-Object scope -CEQ $scope)
        $covered = @($rows | Where-Object status -CEQ 'passed').Count
        $percent = if ($rows.Count) { 100.0 * $covered / $rows.Count }
        $status = Measure-Scope $rows
        if ($status -ceq 'passed' -and $percent -lt $threshold) { $status = 'failed' }
        $coverage[$scope] = [pscustomobject]@{
            covered=$covered; required=$rows.Count; percent=$percent; threshold=$threshold; status=$status
        }
    }
    $result['obligations'] = @($checks)
    $result['executedObligationCoverageByScope'] = [pscustomobject]$coverage
    $result['featureAcceptance'] = Measure-Scope @(
        $decisions | Where-Object scope -CEQ 'consumer'
        $coverage.consumer
    )
    $result['ownerAcceptance'] = Measure-Scope @(
        $decisions | Where-Object scope -CEQ 'owner'
        $coverage.owner
    )
    $result['systemAcceptance'] = Measure-Scope @(
        $decisions | Where-Object scope -CEQ 'system'
        $coverage.system
    )
    $result['releaseAcceptance'] = Measure-Scope (@($decisions) + @($coverage.Values))
}
[pscustomobject]$result
