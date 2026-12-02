#requires -Version 7.4
param([Parameter(Mandatory)][string]$FixtureProjectRoot)
. "$PSScriptRoot/../scripts/Common.ps1"
$source = (Resolve-Path -LiteralPath $FixtureProjectRoot).Path
$scratch = Join-Path ([IO.Path]::GetTempPath()) "impact-regression-$([Guid]::NewGuid())"
$null = New-Item -ItemType Directory -Path "$scratch/engineering/features"
try {
    Copy-Item -LiteralPath "$source/coverage-policy.yaml" -Destination $scratch
    $index = Get-Content -LiteralPath "$source/engineering/feature-index.json" -Raw | ConvertFrom-Json -AsHashtable
    $index | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath "$scratch/engineering/feature-index.json"
    function Get-ParentPath([string]$Path) { $Path.Substring(0,$Path.LastIndexOf('/')) }
    $authDir = Get-ParentPath $index.features['AUTH-01']
    $updateDir = Get-ParentPath $index.features['PROD-03']
    $authModel = "$authDir/models/auth-01/Auth01.tla"
    $updateModel = "$updateDir/models/update-product/specification.md"
    $shared = 'engineering/shared/decisions.md'
    $null = New-Item -ItemType Directory -Path "$scratch/engineering/shared"
    Set-Content -LiteralPath "$scratch/$shared" -Value '# Decision shared with Update Product'
    foreach ($id in $index.features.Keys) {
        $path = $index.features[$id]
        $dir = Get-ParentPath $path
        $manifest = Get-Content -LiteralPath "$source/$path" -Raw | ConvertFrom-Json -AsHashtable
        $null = New-Item -ItemType Directory -Path "$scratch/$dir"
        foreach ($property in 'requirements','architecture') {
            if ($manifest.Contains($property)) {
                Copy-Item -LiteralPath "$source/$dir/$($manifest[$property])" -Destination "$scratch/$dir/$($manifest[$property])"
            }
        }
        if ($id -ceq 'AUTH-01') { $manifest['modelArtifacts'] = @('models/auth-01/Auth01.tla') }
        if ($id -ceq 'PROD-03') {
            $manifest['modelArtifacts'] = @('models/update-product/specification.md')
            $manifest['sharedArtifacts'] = @($shared)
        }
        foreach ($modelPath in $manifest['modelArtifacts']) {
            $null = New-Item -ItemType Directory -Force -Path "$scratch/$dir/$(Get-ParentPath $modelPath)"
            Copy-Item -LiteralPath "$source/$dir/$modelPath" -Destination "$scratch/$dir/$modelPath"
        }
        $manifest | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath "$scratch/$path"
    }

    $resolve = "$PSScriptRoot/../scripts/Resolve-FeatureContext.ps1"
    $measure = "$PSScriptRoot/../scripts/Get-FeatureImpact.ps1"
    $aliasDiagnostic = $null
    try { $null = & $measure -ProjectRoot $scratch -ChangedPaths $updateModel.Replace('/','\') }
    catch { $aliasDiagnostic = Get-GovernanceDiagnostic $_ }
    if (!$aliasDiagnostic -or $aliasDiagnostic.code -cne 'ARTIFACT_PATH_NONCANONICAL') {
        throw 'Impact path alias was not rejected by the shared canonical contract'
    }
    foreach ($id in $index.features.Keys) { $null = & $resolve -ProjectRoot $scratch -FeatureId $id -WriteArtifacts }
    function Get-Rows($Result) {
        $table = @{}
        foreach ($row in $Result.features) { $table[$row.featureId] = $row }
        return $table
    }
    function Assert-Impact($Row,[string]$Impact,[string]$Reuse) {
        if ($Row.impact -cne $Impact -or $Row.reuse -cne $Reuse) {
            throw "$($Row.featureId) expected $Impact / $Reuse, got $($Row.impact) / $($Row.reuse)"
        }
    }
    function Assert-Reason($Row,[string]$Kind,[string]$Path,[string]$ArtifactKind) {
        $match = @($Row.impactReasons | Where-Object {
            $_.kind -ceq $Kind -and $_.artifactPath -ceq $Path -and $_.artifactKind -ceq $ArtifactKind -and
                $null -eq $_.requirementId
        })
        if ($match.Count -ne 1) { throw "$($Row.featureId) missing unique reason $Kind / $Path / $ArtifactKind" }
    }

    $pin = Get-Hash $scratch $updateModel
    Add-Content -LiteralPath "$scratch/$updateModel" -Value '<!-- Documentation edit -->'
    $rows = Get-Rows (& $measure -ProjectRoot $scratch -PreviousHashes @{$updateModel=$pin})
    Assert-Impact $rows['PROD-03'] 'direct' 'blocked'
    Assert-Reason $rows['PROD-03'] 'feature-owned' $updateModel 'model'
    if ($rows['PROD-03'].savedContext -cne 'stale-or-invalid') { throw 'Saved context did not become stale' }
    foreach ($id in 'AUTH-01','PROD-01','PROD-02') { Assert-Impact $rows[$id] 'no-declared-impact' 'requires-phase-review' }

    $null = & $resolve -ProjectRoot $scratch -FeatureId PROD-03 -WriteArtifacts
    $authManifest = Get-Content -LiteralPath "$scratch/$($index.features['AUTH-01'])" -Raw | ConvertFrom-Json -AsHashtable
    $updateManifest = Get-Content -LiteralPath "$scratch/$($index.features['PROD-03'])" -Raw | ConvertFrom-Json -AsHashtable
    $req = "$authDir/$($authManifest.requirements)"
    $architecture = "$updateDir/$($updateManifest.architecture)"
    $rows = Get-Rows (& $measure -ProjectRoot $scratch -ChangedPaths @($authModel,$req,$architecture,$shared,'coverage-policy.yaml') -ChangedRequirementIds @('AUTH-01-ACCESS'))
    Assert-Impact $rows['AUTH-01'] 'direct' 'blocked'
    Assert-Impact $rows['PROD-02'] 'dependency' 'blocked'
    Assert-Impact $rows['PROD-03'] 'direct' 'blocked'
    Assert-Reason $rows['AUTH-01'] 'feature-owned' $authModel 'model'
    Assert-Reason $rows['AUTH-01'] 'feature-owned' $req 'requirements'
    Assert-Reason $rows['PROD-02'] 'direct-dependency' $authModel 'model'
    Assert-Reason $rows['PROD-03'] 'transitive-dependency' $authModel 'model'
    Assert-Reason $rows['PROD-03'] 'feature-owned' $architecture 'architecture'
    Assert-Reason $rows['PROD-03'] 'shared-artifact' $shared 'shared'
    Assert-Reason $rows['PROD-03'] 'policy' 'coverage-policy.yaml' 'policy'
    if ('AUTH-01-ACCESS-PI1' -cnotin $rows['PROD-03'].affectedPropertyIntents) {
        throw 'Inherited requirements lost their property intents'
    }
    if (!@($rows['PROD-03'].impactReasons | Where-Object {
        $_.kind -ceq 'transitive-dependency' -and $_.ownerFeatureId -ceq 'AUTH-01' -and $_.requirementId -ceq 'AUTH-01-ACCESS'
    }).Count) { throw 'Explicit inherited requirement change lacks ownership and dependency distance' }

    $undeclaredPath = "$updateDir/undeclared.md"
    $rows = Get-Rows (& $measure -ProjectRoot $scratch -ChangedPaths $undeclaredPath)
    foreach ($id in $index.features.Keys) {
        Assert-Impact $rows[$id] 'potential' 'blocked'
        Assert-Reason $rows[$id] 'unknown-artifact' $undeclaredPath 'unknown'
    }

    $consumerPath = "$scratch/$($index.features['PROD-02'])"
    $consumer = Get-Content -LiteralPath $consumerPath -Raw | ConvertFrom-Json -AsHashtable
    $consumer.dependencies = @('MISSING-01')
    $consumer | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $consumerPath
    $rows = Get-Rows (& $measure -ProjectRoot $scratch)
    Assert-Impact $rows['PROD-03'] 'blocked' 'blocked'
    if ('context-unavailable' -cnotin $rows['PROD-03'].impactReasons.kind) { throw 'Missing metadata lacks a conservative impact reason' }

    'Feature impact model ownership, dependency distance, shared and policy reasons, and conservative reuse passed.'
} finally {
    $target = [IO.Path]::GetFullPath($scratch)
    if ([IO.Path]::GetDirectoryName($target) -eq [IO.Path]::GetTempPath().TrimEnd([IO.Path]::DirectorySeparatorChar) -and
        [IO.Path]::GetFileName($target) -like 'impact-regression-*') { Remove-Item -LiteralPath $target -Recurse -Force }
}
