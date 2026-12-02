#Requires -Version 7.4
[CmdletBinding(DefaultParameterSetName='Measure')]
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$PlanPath,
    [Parameter(Mandatory, ParameterSetName='Plan')][switch]$PlanOnly,
    [Parameter(Mandatory, ParameterSetName='Measure')][string]$CampaignId,
    [Parameter(Mandatory, ParameterSetName='Measure')][string]$ReportPath,
    [Parameter(Mandatory, ParameterSetName='Measure')][string]$ExecutionPath,
    [Parameter(ParameterSetName='Measure')][string]$ReviewPath,
    [Parameter(ParameterSetName='Measure')][System.Collections.IDictionary]$RecoveryEvidence = @{}
)
$governance = "$PSScriptRoot/../../../../verification-governance/scripts"
. "$governance/Common.ps1"
. "$PSScriptRoot/SupplementalMutationEvidence.ps1"
. "$PSScriptRoot/NativeMutationCampaign.ps1"

function Read-LocalJson([string]$Path, [string]$Schema) {
    $raw = Get-Content -LiteralPath (Resolve-Artifact $ProjectRoot $Path) -Raw
    Assert-UniqueJsonKeys $raw
    if ($Schema -and -not (Test-Json -Json $raw -SchemaFile "$PSScriptRoot/../schemas/$Schema.schema.json")) {
        throw "Invalid $Schema"
    }
    ConvertFrom-Json -InputObject $raw -AsHashtable
}

function Assert-Unique([string[]]$Values, [string]$Label) {
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($value in $Values) {
        if (-not $seen.Add($value)) { throw "Duplicate ${Label}: $value" }
    }
}

$plan = Read-LocalJson $PlanPath 'mutation-execution-plan'
$policy = Read-Policy $ProjectRoot
$allowNativeTimeoutCredit = $policy.approval.status -ceq 'approved' -and
    $policy.implementationVerification['allowNativeTimeoutDetectionCredit'] -eq $true
$requiredCampaign = @($plan.campaigns | Where-Object kind -CEQ 'acceptance')
if ($requiredCampaign.Count -ne 1) { throw 'Expected exactly one acceptance campaign' }
if (Compare-Object @($plan.productionScope) @($requiredCampaign[0].scope) -CaseSensitive) {
    throw 'Acceptance campaign scope differs from the frozen production scope'
}
Assert-Unique $plan.campaigns.id 'campaign ID'
Assert-UniqueArtifactPaths $plan.productionScope
Assert-Unique @($plan.criticalObligations | ForEach-Object id) 'critical obligation ID'
if ($plan.riskProfile -ceq 'critical' -and -not $plan.criticalObligations.Count) {
    throw 'Critical scope requires explicit critical mutation obligations'
}
$requiredInputs = @('coverage-policy.yaml', $plan.greenEvidence) + @($plan.productionScope)
foreach ($candidate in $plan.campaigns) {
    Assert-UniqueArtifactPaths $candidate.scope
    Assert-UniqueArtifactPaths $candidate.testProjects
    Assert-UniqueArtifactPaths $candidate.testSources
    if ($candidate.kind -cin @('pilot','recovery') -and @($candidate.scope | Where-Object { $_ -cnotin $plan.productionScope }).Count) {
        throw 'Pilot or recovery scope must be a subset of the acceptance scope'
    }
    foreach ($file in $candidate.scope) {
        if (-not $file.StartsWith("$($candidate.productionRoot)/", [StringComparison]::Ordinal)) {
            throw "Mutation source is outside the planned production root: $file"
        }
    }
    $requiredInputs += @($candidate.scope) + @($candidate.testProjects) + @($candidate.testSources) + $candidate.configuration
}
foreach ($obligation in $plan.criticalObligations) {
    if ($obligation.file -cnotin $plan.productionScope) { throw "Critical obligation outside acceptance scope: $($obligation.id)" }
}
$recoveries = @($plan.campaigns | Where-Object kind -CEQ 'recovery')
if ($recoveries.Count) { $requiredInputs += $plan.recoveryEnvironment }
Assert-Hashes $plan.inputs $ProjectRoot $requiredInputs
if ($recoveries.Count) { Test-StrykerRecoveryPlan $requiredCampaign[0] $recoveries $plan.recoveryEnvironment }
foreach ($candidate in $plan.campaigns) {
    $configuration = (Read-LocalJson $candidate.configuration '')['stryker-config']
    if ($configuration['test-runner'] -cne $candidate.runner -or
        $configuration['coverage-analysis'] -cne $candidate.coverageAnalysis -or
        $configuration.concurrency -ne $candidate.parallelism) {
        throw "Stryker settings differ from plan: $($candidate.id)"
    }
}

$baselineInputs = @($plan.inputs.Keys | Where-Object { $_ -cne $plan.greenEvidence -and $_ -cnotin $plan.campaigns.configuration })
$null = & "$governance/Test-VerificationEvidence.ps1" -ProjectRoot $ProjectRoot -Path (Resolve-Artifact $ProjectRoot $plan.greenEvidence) -RequiredInputs $baselineInputs -RequirePassed
$green = Read-LocalJson $plan.greenEvidence ''
if (-not @($green.gates | Where-Object { $_.id -ceq $plan.greenGateId -and $_.status -ceq 'passed' }).Count) {
    throw 'Approved GREEN gate is absent from baseline evidence'
}
$threshold = $policy.riskProfiles[$plan.riskProfile].mutationScore
if ($PlanOnly) {
    [pscustomobject]@{ status = 'ready'; planSha256 = Get-Hash $ProjectRoot $PlanPath; acceptanceScope = $plan.acceptanceScope; threshold = $threshold }
    return
}

$campaign = @($plan.campaigns | Where-Object id -CEQ $CampaignId)
if ($campaign.Count -ne 1 -or $campaign[0].kind -ceq 'recovery') { throw "Unknown campaign: $CampaignId" }
$campaign = $campaign[0]
if ($RecoveryEvidence.Count -and $campaign.kind -cne 'acceptance') {
    throw 'Recovery evidence may only contribute to the primary acceptance campaign'
}
$primaryRun = Read-StrykerCampaign $campaign $ReportPath $ExecutionPath
if ($primaryRun.blockedReason) {
    [pscustomobject]@{ status='blocked'; acceptanceStatus='blocked'; reason=$primaryRun.blockedReason }
    return
}
$rows = @($primaryRun.rows)
$nativeScore = $primaryRun.nativeScore
$elapsedSeconds = $primaryRun.elapsedSeconds
$targetedCampaigns = @()
if ($RecoveryEvidence.Count) {
    $targetedCampaigns = @(Join-StrykerRecovery $rows $primaryRun $RecoveryEvidence $ReportPath $ExecutionPath)
}

$review = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$reviewSnapshot = $null
if ($ReviewPath) {
    $reviewRecord = Read-LocalJson $ReviewPath 'mutation-dispositions'
    if ($reviewRecord.schemaVersion -ne 2) { throw 'Official dispositions require version 2 provenance and review evidence' }
    $reviewSnapshot = $reviewRecord.snapshotPath
    Assert-Hashes $plan.inputs $ProjectRoot @($reviewSnapshot)
    Assert-Hashes $reviewRecord.inputs $ProjectRoot (@($PlanPath,$ReportPath,$ExecutionPath) + @($reviewRecord.dispositions.evidencePath))
    Read-ReviewedSnapshot $reviewSnapshot $plan
    Assert-Unique $reviewRecord.dispositions.id 'reviewed mutant ID'
    Assert-UniqueArtifactPaths $reviewRecord.dispositions.evidencePath
    foreach ($row in $reviewRecord.dispositions) {
        $review[$row.id] = $row
    }
}

foreach ($row in $rows) {
    if (!$review.ContainsKey($row.id)) { continue }
    if ($row['detectionMechanism'] -ceq 'native-timeout') {
        throw "Conflicting supplemental disposition for an admitted native timeout: $($row.id)"
    }
    if ($row.Contains('targetedCampaign') -and
        ($row.status -ceq 'killed' -or ($row.status -ceq 'survived' -and $review[$row.id].status -cne 'equivalent'))) {
        throw "Conflicting literal and targeted dispositions require review: $($row.id)"
    }
    $allowReviewedDetection = $policy.approval.status -ceq 'approved' -and
        $policy.implementationVerification['allowReviewedExecutionDetections'] -eq $true
    Set-SupplementalDisposition $row $review[$row.id] $plan $campaign $primaryRun.execution $primaryRun.namesById $reviewSnapshot $allowReviewedDetection
    $null = $review.Remove($row.id)
}
if ($review.Count) { throw 'Disposition for unknown or out-of-scope mutant' }

$nativeCandidateCounts = [ordered]@{}
foreach ($row in $rows) {
    if (!$nativeCandidateCounts.Contains($row.nativeStatus)) { $nativeCandidateCounts[$row.nativeStatus]=0 }
    $nativeCandidateCounts[$row.nativeStatus]++
}
$supplementalKilled = @($rows | Where-Object { $_.Contains('supplementalEvidencePath') -and $_.status -ceq 'killed' }).Count
$reviewedInvalid = @($rows | Where-Object status -CEQ 'invalid').Count
$reviewedEquivalent = @($rows | Where-Object status -CEQ 'equivalent').Count
$detectionMechanisms = [ordered]@{}
foreach ($group in $rows | Where-Object status -CEQ 'killed' | Group-Object detectionMechanism) {
    $detectionMechanisms[$group.Name] = $group.Count
}

$critical = @(
    foreach ($obligation in $plan.criticalObligations | Where-Object { $_.file -cin $campaign.scope }) {
        $matching = @($rows | Where-Object {
            $_.file -ceq $obligation.file -and $_.mutator -ceq $obligation.mutator -and $_.replacement -ceq $obligation.replacement -and
            $_.location.start.line -eq $obligation.location.start.line -and $_.location.start.column -eq $obligation.location.start.column -and
            $_.location.end.line -eq $obligation.location.end.line -and $_.location.end.column -eq $obligation.location.end.column
        })
        if ($matching.Count -gt 1) { throw "Ambiguous critical candidate for $($obligation.id)" }
        $detected = $false
        if ($matching.Count) {
            $matching[0].critical = $true
            $detected = $matching[0].status -ceq 'killed' -and @($matching[0].killingTests | Where-Object { $_ -cin $obligation.acceptedKillingTests }).Count -gt 0
        } else {
            $rows += @{id="obligation:$($obligation.id)";status='unresolved';critical=$true}
        }
        [pscustomobject]@{ id=$obligation.id; status=if ($detected) {'detected'} else {'unresolved'} }
    }
)
$score = & "$PSScriptRoot/Measure-ImplementationMutation.ps1" -Mutants $rows -Threshold $threshold -RequireCritical:$policy.implementationVerification.criticalMutationsMustBeDetected | ConvertFrom-Json -AsHashtable
$status = if ($elapsedSeconds -gt $campaign.budgetSeconds -or @($rows | Where-Object nativeStatus -CEQ 'Pending').Count -or
    ($allowNativeTimeoutCredit -and ($primaryRun.execution.status -cnotin @('passed','pending') -or $primaryRun.execution.blockers.Count))) { 'blocked' }
elseif ($score.status -cne 'measured') { $score.status }
elseif ($policy.implementationVerification.criticalMutationsMustBeDetected -and @($critical | Where-Object status -CNE 'detected').Count) { 'failed' }
else { 'measured' }

foreach ($row in $rows) {
    $row.acceptanceDisposition = switch -CaseSensitive ($row.status) {
        'killed' { 'detected' }
        'tool-error' { 'blocked' }
        'invalid' { 'excluded' }
        'equivalent' { 'excluded' }
        default { 'undetected' }
    }
    if ($row.acceptanceDisposition -ceq 'detected') {
        $row.Remove('creditWithheldReason')
    } elseif (!$row['creditWithheldReason']) {
        $row.creditWithheldReason = switch -CaseSensitive ($row.status) {
            'timed-out' {
                if (($row['targetedStatus'] ?? $row['nativeStatus']) -ceq 'Timeout' -and !$row.Contains('supplementalEvidencePath')) {
                    'The active policy does not enable native timeout detection credit.'
                } else { 'Supplemental timeout lacks admitted attribution.' }
            }
            'unresolved' { $row['targetedStatusReason'] ?? $row['nativeStatusReason'] ?? 'No admissible detection or reviewed exclusion.' }
            'tool-error' { $row['nativeStatusReason'] ?? 'Execution evidence identifies a tool failure.' }
            'survived' { 'Selected tests passed.' }
            'no-coverage' { 'No test coverage was reported for this candidate.' }
            default { $row['reason'] ?? 'Independently reviewed exclusion.' }
        }
    }
}

[pscustomobject]@{
    status=$status
    acceptanceStatus=if ($campaign.kind -ceq 'pilot' -or $status -ceq 'measured') {'pending'} else {$status}
    scope=$plan.acceptanceScope
    campaign=$CampaignId
    kind=$campaign.kind
    planSha256=Get-Hash $ProjectRoot $PlanPath
    executionSha256=Get-Hash $ProjectRoot $ExecutionPath
    reportSha256=Get-Hash $ProjectRoot $ReportPath
    reviewSha256=if ($ReviewPath) { Get-Hash $ProjectRoot $ReviewPath } else { $null }
    nativeScore=$nativeScore
    nativeCandidateCounts=$nativeCandidateCounts
    targetedKilled=@($rows | Where-Object { $_.Contains('targetedCampaign') -and $_.status -ceq 'killed' -and !$_.Contains('supplementalEvidencePath') }).Count
    targetedCampaigns=$targetedCampaigns
    supplementalKilled=$supplementalKilled
    detectionMechanisms=$detectionMechanisms
    reviewedInvalid=$reviewedInvalid
    reviewedEquivalent=$reviewedEquivalent
    unresolved=@($rows | Where-Object status -CIn @('unresolved','timed-out','no-coverage')).Count
    survivingExecutable=@($rows | Where-Object status -CEQ 'survived').Count
    elapsedSeconds=$elapsedSeconds
    policyScore=$score.score
    policyThreshold=$threshold
    policyDenominator=$score.denominator
    killed=$score.killed
    criticalObligations=$critical
    mutants=$rows
}
