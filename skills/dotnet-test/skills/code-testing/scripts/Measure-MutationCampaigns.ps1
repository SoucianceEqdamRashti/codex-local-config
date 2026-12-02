#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$PlanPath,
    [Parameter(Mandatory)]$CampaignEvidence
)
. "$PSScriptRoot/../../../../verification-governance/scripts/Common.ps1"
$measure = "$PSScriptRoot/Measure-StrykerMutation.ps1"
$validated = & $measure -ProjectRoot $ProjectRoot -PlanPath $PlanPath -PlanOnly
$plan = Get-Content -LiteralPath (Resolve-Artifact $ProjectRoot $PlanPath) -Raw | ConvertFrom-Json -AsHashtable
$required = @($plan.campaigns | Where-Object { $_.kind -cin @('acceptance','shared-regression') })
$recovery = @($plan.campaigns | Where-Object kind -CEQ 'recovery')
$recoveryIds = @($recovery | ForEach-Object id)
$recoveryEvidence = [ordered]@{}
$seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($id in $CampaignEvidence.Keys) {
    if ($id -cnotin @($required.id) -and $id -cnotin $recoveryIds) { throw "Unknown or pilot campaign cannot satisfy acceptance: $id" }
    $entry = $CampaignEvidence[$id]
    if ($id -cin $recoveryIds) { $recoveryEvidence[$id] = $entry }
    foreach ($key in 'reportPath','executionPath') {
        if (!$entry.Contains($key) -or !$entry[$key] -or !$seen.Add($entry[$key])) {
            throw "Missing or reused campaign artifact: $id/$key"
        }
    }
}
$results = foreach ($campaign in $required) {
    if (!$CampaignEvidence.Contains($campaign.id)) {
        [pscustomobject]@{campaign=$campaign.id; status='pending'; reason='Required campaign evidence is missing'}
        continue
    }
    $entry = $CampaignEvidence[$campaign.id]
    $arguments = @{
        ProjectRoot=$ProjectRoot; PlanPath=$PlanPath; CampaignId=$campaign.id
        ReportPath=$entry.reportPath; ExecutionPath=$entry.executionPath
    }
    if ($entry.Contains('reviewPath')) { $arguments.ReviewPath=$entry.reviewPath }
    if ($campaign.kind -ceq 'acceptance') { $arguments.RecoveryEvidence=$recoveryEvidence }
    & $measure @arguments
}
$states = @($results | ForEach-Object status)
$status = if ($states -contains 'failed') {'failed'}
    elseif ($states -contains 'blocked') {'blocked'}
    elseif ($recoveryEvidence.Count -eq $recovery.Count -and $states.Count -eq $required.Count -and @($states | Where-Object { $_ -ne 'measured' }).Count -eq 0) {'passed'}
    else {'pending'}
[pscustomobject]@{
    status=$status
    scope=$validated.acceptanceScope
    planSha256=$validated.planSha256
    missingRecoveryCampaigns=@($recovery | Where-Object { !$recoveryEvidence.Contains($_.id) } | ForEach-Object id)
    campaigns=@($results)
}
