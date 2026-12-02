#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [string[]]$ChangedPaths = @(),
    [string[]]$ChangedRequirementIds = @(),
    [System.Collections.IDictionary]$PreviousHashes = @{}
)
. "$PSScriptRoot/Common.ps1"

function Select-ImpactStrings([string[]]$Values) {
    $unique = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($value in $Values) { $null = $unique.Add($value) }
    $result = [string[]]@($unique)
    [Array]::Sort($result,[StringComparer]::Ordinal)
    $result
}

function New-ImpactReason($Kind,$ArtifactPath,$ArtifactKind,$OwnerFeatureId,$RequirementId) {
    [ordered]@{
        kind=$Kind; artifactPath=$ArtifactPath; artifactKind=$ArtifactKind
        ownerFeatureId=$OwnerFeatureId; requirementId=$RequirementId
    }
}

Assert-UniqueArtifactPaths $ChangedPaths
Assert-UniqueArtifactPaths @($PreviousHashes.Keys)
$resolvedPaths = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
foreach ($path in (Select-ImpactStrings (@($ChangedPaths) + @($PreviousHashes.Keys)))) {
    try { $resolvedPaths[$path] = Resolve-Artifact $ProjectRoot $path }
    catch {
        $diagnostic = Get-GovernanceDiagnostic $_
        if (!$diagnostic -or $diagnostic.code -cne 'ARTIFACT_NOT_FOUND') { throw }
    }
}
foreach ($path in $PreviousHashes.Keys) {
    if ($PreviousHashes[$path] -cnotmatch '^[a-f0-9]{64}$') { throw "Invalid SHA-256: $path" }
    if (!$resolvedPaths.ContainsKey($path) -or
        (Get-FileHash -LiteralPath $resolvedPaths[$path] -Algorithm SHA256).Hash.ToLowerInvariant() -cne $PreviousHashes[$path]) {
        $ChangedPaths += $path
    }
}
$ChangedPaths = @(Select-ImpactStrings $ChangedPaths)
$ChangedRequirementIds = @(Select-ImpactStrings $ChangedRequirementIds)

$indexPath = 'engineering/feature-index.json'
$index = Read-Record (Resolve-Artifact $ProjectRoot $indexPath) 'feature-index.schema.json'
$knownPaths = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$knownRequirements = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$null = $knownPaths.Add($indexPath)
$contexts = [ordered]@{}
$blocked = @{}
$ownedArtifacts = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$sharedArtifacts = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$indexedManifests = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)

function Add-ImpactOwnership($Path,$Owner,$Kind) {
    if (!$ownedArtifacts.ContainsKey($Path)) { $ownedArtifacts[$Path] = [Collections.Generic.List[object]]::new() }
    $ownedArtifacts[$Path].Add(@{featureId=$Owner;artifactKind=$Kind})
}

function Register-ImpactManifest($Path,$Owner) {
    if (!$indexedManifests.Add($Path)) { return }
    $manifest = Read-Record (Resolve-Artifact $ProjectRoot $Path) 'feature.schema.json'
    $dir = $Path.Substring(0,$Path.LastIndexOf('/'))
    Add-ImpactOwnership $Path $Owner 'manifest'
    foreach ($property in 'requirements','architecture') {
        if ($manifest.Contains($property)) { Add-ImpactOwnership "$dir/$($manifest[$property])" $Owner $property }
    }
    foreach ($modelPath in $manifest['modelArtifacts']) { Add-ImpactOwnership "$dir/$modelPath" $Owner 'model' }
    foreach ($sharedPath in @($manifest.sharedRequirements) + @($manifest.sharedArtifacts)) {
        $null = $sharedArtifacts.Add($sharedPath)
    }
}

function Get-ArtifactImpactReason($Context,$Path,$RequirementId) {
    if ($Path -ceq $Context.policyPath) {
        New-ImpactReason 'policy' $Path 'policy' $null $RequirementId
    } elseif ($sharedArtifacts.Contains($Path)) {
        New-ImpactReason 'shared-artifact' $Path 'shared' $null $RequirementId
    } elseif ($ownedArtifacts.ContainsKey($Path)) {
        foreach ($owner in $ownedArtifacts[$Path]) {
            if ($owner.featureId -cnotin $Context.features) { continue }
            $kind = if ($owner.featureId -ceq $Context.featureId) {'feature-owned'}
                elseif ($owner.featureId -cin $Context.directDependencies) {'direct-dependency'}
                else {'transitive-dependency'}
            New-ImpactReason $kind $Path $owner.artifactKind $owner.featureId $RequirementId
        }
    } else {
        New-ImpactReason 'unclassified-input' $Path 'unknown' $null $RequirementId
    }
}

$ids = [string[]]@($index.features.Keys)
[Array]::Sort($ids,[StringComparer]::Ordinal)
foreach ($id in $ids) {
    try {
        $current = & "$PSScriptRoot/Resolve-FeatureContext.ps1" -ProjectRoot $ProjectRoot -FeatureId $id -IncludeView |
            ConvertFrom-Json -AsHashtable
        foreach ($ownerId in $current.context.featureManifests.Keys) {
            Register-ImpactManifest $current.context.featureManifests[$ownerId] $ownerId
        }
        $contexts[$id] = $current
        foreach ($path in @($current.context.inputs.Keys) + @($current.context.evidencePaths)) { $null = $knownPaths.Add($path) }
        foreach ($key in $current.context.requirementOwners.Keys) { $null = $knownRequirements.Add($key) }
    }
    catch {
        $blocked[$id] = $_.Exception.Message
    }
}
$unknownPaths = @($ChangedPaths | Where-Object { !$knownPaths.Contains($_) })
$unknownRequirements = @($ChangedRequirementIds | Where-Object { !$knownRequirements.Contains($_) })

$results = foreach ($id in $ids) {
    if ($blocked.ContainsKey($id)) {
        $reasons = @(New-ImpactReason 'context-unavailable' $null $null $null $null)
        if ('coverage-policy.yaml' -cin $ChangedPaths) {
            $reasons += New-ImpactReason 'policy' 'coverage-policy.yaml' 'policy' $null $null
        }
        [ordered]@{featureId=$id;impact='blocked';reason=$blocked[$id];reuse='blocked';impactReasons=$reasons}
        continue
    }
    $context = $contexts[$id].context
    $changedInputs = @($ChangedPaths | Where-Object { $context.inputs.Contains($_) })
    $changedEvidence = @($ChangedPaths | Where-Object { $_ -cin $context.evidencePaths })
    $changedIds = @($ChangedRequirementIds | Where-Object { $context.requirementOwners.Contains($_) })
    $affected = @($contexts[$id].requirements.requirements | Where-Object {
        $_.id -cin $changedIds -or $context.requirementOwners[$_.id] -cin $changedInputs
    })

    $savedStatus = 'missing'
    $savedPath = $context.requirementsPath -replace 'requirements.json$','feature-context.json'
    if (Test-Path -LiteralPath (Join-Path $ProjectRoot $savedPath)) {
        try {
            $saved = Get-Content -LiteralPath (Resolve-Artifact $ProjectRoot $savedPath) -Raw | ConvertFrom-Json -AsHashtable
            $pins = [ordered]@{}
            foreach ($path in $saved.inputs.Keys) { $pins[$path] = $saved.inputs[$path] }
            foreach ($path in $savedPath,$context.requirementsPath) { $pins[$path] = Get-Hash $ProjectRoot $path }
            & "$PSScriptRoot/Test-FeatureContext.ps1" -ProjectRoot $ProjectRoot -RequirementsPath $context.requirementsPath -Inputs $pins
            $savedStatus = 'current'
        } catch { $savedStatus = 'stale-or-invalid' }
    }

    $reasons = @(
        foreach ($path in $changedInputs) { Get-ArtifactImpactReason $context $path $null }
        foreach ($key in $changedIds) { Get-ArtifactImpactReason $context $context.requirementOwners[$key] $key }
        foreach ($path in $changedEvidence) { New-ImpactReason 'evidence-changed' $path 'evidence' $null $null }
        foreach ($path in $unknownPaths) { New-ImpactReason 'unknown-artifact' $path 'unknown' $null $null }
        foreach ($key in $unknownRequirements) { New-ImpactReason 'unknown-requirement' $null 'requirements' $null $key }
        if ($savedStatus -ceq 'stale-or-invalid') { New-ImpactReason 'saved-context-stale' $savedPath 'context' $null $null }
        if ($indexPath -cin $ChangedPaths) { New-ImpactReason 'registry' $indexPath 'registry' $null $null }
    )
    $direct = @($reasons | Where-Object kind -CEQ 'feature-owned').Count -gt 0
    $impact = if ($direct) {'direct'} elseif ($changedInputs.Count -or $affected.Count) {'dependency'} elseif (
        $unknownPaths.Count -or $unknownRequirements.Count -or $savedStatus -eq 'stale-or-invalid' -or $changedEvidence.Count -or
        ($indexPath -cin $ChangedPaths -and $savedStatus -ne 'current')
    ) {'potential'} else {'no-declared-impact'}
    $actions = switch ($impact) {
        direct {'Regenerate context and revalidate affected downstream verification.'}
        dependency {'Review and revalidate consumers of the changed dependency.'}
        potential {'Resolve undeclared impacts before reusing verification evidence.'}
        default {'Check phase scope, evidence status, tools, environment and exact hashes before reuse.'}
    }
    [ordered]@{
        featureId=$id;impact=$impact
        impactReasons=$reasons
        changedInputs=$changedInputs;changedEvidence=$changedEvidence
        affectedRequirements=@($affected | ForEach-Object id)
        affectedPropertyIntents=@($affected | ForEach-Object { $_.formalVerification.propertyIntent } | ForEach-Object id)
        possiblyAffectedModels=@(if ($impact -ne 'no-declared-impact') { $context.modelPaths })
        configuredEvidence=@($context.evidencePaths)
        savedContext=$savedStatus
        reuse=if ($impact -eq 'no-declared-impact' -and $savedStatus -eq 'current') {'requires-phase-review'} else {'blocked'}
        requiredAction=$actions
    }
}
[pscustomobject]@{
    schemaVersion=1; unmappedPaths=$unknownPaths; unmappedRequirements=$unknownRequirements; features=@($results)
}
