#requires -Version 7.4
param([Parameter(Mandatory)][string]$FixtureProjectRoot)
. "$PSScriptRoot/../scripts/Common.ps1"
$source = (Resolve-Path -LiteralPath $FixtureProjectRoot).Path
$scratch = Join-Path ([IO.Path]::GetTempPath()) "context-regression-$([Guid]::NewGuid())"
$null = New-Item -ItemType Directory -Path "$scratch/engineering/features"
try {
    Copy-Item -LiteralPath "$source/coverage-policy.yaml" -Destination $scratch
    $indexPath = 'engineering/feature-index.json'
    Copy-Item -LiteralPath "$source/$indexPath" -Destination "$scratch/$indexPath"
    $index = Get-Content -LiteralPath "$scratch/$indexPath" -Raw | ConvertFrom-Json -AsHashtable
    foreach ($manifest in $index.features.Values) {
        $dir = Split-Path -Parent $manifest
        $null = New-Item -ItemType Directory -Path "$scratch/$dir"
        $record = Get-Content -LiteralPath "$source/$manifest" -Raw | ConvertFrom-Json -AsHashtable
        Copy-Item -LiteralPath "$source/$manifest" -Destination "$scratch/$manifest"
        foreach ($key in 'requirements','architecture') {
            if ($record.Contains($key)) { Copy-Item -LiteralPath "$source/$dir/$($record[$key])" -Destination "$scratch/$dir/$($record[$key])" }
        }
        foreach ($path in @($record.sharedRequirements)+@($record.sharedArtifacts)) {
            $null = New-Item -ItemType Directory -Force -Path "$scratch/$(Split-Path -Parent $path)"
            Copy-Item -LiteralPath "$source/$path" -Destination "$scratch/$path"
        }
    }

    $resolve = "$PSScriptRoot/../scripts/Resolve-FeatureContext.ps1"
    $verify = "$PSScriptRoot/../scripts/Test-FeatureContext.ps1"
    function Resolve-TestContext { & $resolve -ProjectRoot $scratch -FeatureId PROD-03 -WriteArtifacts | ConvertFrom-Json -AsHashtable }
    function Verify-TestContext($Context) {
        $inputMap = $Context.inputs
        foreach ($path in $viewPath,$contextPath) { $inputMap[$path] = Get-Hash $scratch $path }
        & $verify -ProjectRoot $scratch -RequirementsPath $viewPath -Inputs $inputMap
    }
    function Confirm-Rejection([scriptblock]$Action,[string]$Message) {
        try { & $Action | Out-Null } catch { if ($_.Exception.Message -like "*$Message*") { return }; throw }
        throw "Expected rejection: $Message"
    }
    $context = Resolve-TestContext
    $viewPath = $context.requirementsPath
    $contextPath = $viewPath -replace 'requirements\.json$','feature-context.json'
    Verify-TestContext $context
    $context = Resolve-TestContext
    $before = Get-Hash $scratch $contextPath
    $viewBefore = Get-Hash $scratch $viewPath

    $unrelated = 'engineering/features/EXTRA-01-unrelated/feature.json'
    $null = New-Item -ItemType Directory -Path "$scratch/$(Split-Path -Parent $unrelated)"
    @{featureId='EXTRA-01';name='Unrelated';dependencies=@();status='draft';sharedRequirements=@();sharedArtifacts=@()} |
        ConvertTo-Json | Set-Content -LiteralPath "$scratch/$unrelated"
    $index.features['EXTRA-01'] = $unrelated
    $index | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath "$scratch/$indexPath"
    Verify-TestContext $context
    $context = Resolve-TestContext
    if ((Get-Hash $scratch $contextPath) -cne $before -or (Get-Hash $scratch $viewPath) -cne $viewBefore) {
        throw 'Unrelated registry change rewrote context'
    }
    foreach ($path in $viewPath,$contextPath) {
        $bytes = [IO.File]::ReadAllBytes("$scratch/$path")
        if (($bytes -contains 13) -or ($bytes[0] -ne 123) -or ($bytes[-1] -ne 10)) { throw "Expected canonical UTF-8 LF: $path" }
    }
    $view = Get-Content -LiteralPath "$scratch/$viewPath" -Raw | ConvertFrom-Json -AsHashtable
    $view.title = 'Rehashed local edit'
    $view | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath "$scratch/$viewPath"
    $context.requirementsSha256 = Get-Hash $scratch $viewPath
    $context | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath "$scratch/$contextPath"
    Confirm-Rejection { Verify-TestContext $context } 'canonical'
    $context = Resolve-TestContext
    $consumerManifest = $context.featureManifests['PROD-03']
    $ownerManifest = $context.featureManifests['AUTH-01']
    $consumer = Get-Content -LiteralPath "$scratch/$consumerManifest" -Raw | ConvertFrom-Json -AsHashtable
    $owner = Get-Content -LiteralPath "$scratch/$ownerManifest" -Raw | ConvertFrom-Json -AsHashtable
    $inherited = @($context.requirementResponsibilities.Keys | Where-Object {
        $context.requirementResponsibilities[$_].ownerFeatureId -cne 'PROD-03'
    })
    $dispositions = @($inherited | ForEach-Object {
        @{requirementId=$_; scope='consumer'; rationale='Consumer verifies locally'}
    })
    ($dispositions | Where-Object requirementId -ceq 'AUTH-01-PROVISION').scope = 'owner'
    ($dispositions | Where-Object requirementId -ceq 'AUTH-01-TRACE').scope = 'system'
    $consumer['inheritedRequirementScopes'] = $dispositions
    $consumer | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath "$scratch/$consumerManifest"
    Confirm-Rejection { Resolve-TestContext } 'not authorized by owner'
    $owner['requirementScopes'] = @($dispositions | Where-Object scope -cne 'consumer')
    $owner | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath "$scratch/$ownerManifest"
    $context = Resolve-TestContext
    Verify-TestContext $context
    if ($context.requirementResponsibilities['AUTH-01-PROVISION'].scope -cne 'owner' -or
        $context.requirementResponsibilities['AUTH-01-TRACE'].scope -cne 'system' -or
        $context.requirementResponsibilities['AUTH-01-ACCESS'].scope -cne 'consumer' -or
        $context.requirementOwners.Count -ne 16) { throw 'Incorrect responsibility or incomplete inventory' }

    $consumer['inheritedRequirementScopes'] = @($dispositions | Where-Object requirementId -cne 'AUTH-01-ACCESS')
    $consumer | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath "$scratch/$consumerManifest"
    Confirm-Rejection { Resolve-TestContext } 'omit inherited requirement'
    $consumer['inheritedRequirementScopes'] = @($dispositions) + @($dispositions[0])
    $consumer | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath "$scratch/$consumerManifest"
    Confirm-Rejection { Resolve-TestContext } 'Duplicate inherited requirement scope'
    $consumer['inheritedRequirementScopes'] = $dispositions
    $consumer | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath "$scratch/$consumerManifest"
    $permissions = $owner.requirementScopes
    $owner['requirementScopes'] = @($permissions) + @(@{requirementId='AUTH-01-ACCESS';scope='owner';rationale='Negative fixture'})
    $owner | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath "$scratch/$ownerManifest"
    Confirm-Rejection { Resolve-TestContext } 'Mandatory requirement remains consumer-scoped'
    $owner['requirementScopes'] = $permissions
    $owner | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath "$scratch/$ownerManifest"
    $context = Resolve-TestContext
    $impact = & "$PSScriptRoot/../scripts/Get-FeatureImpact.ps1" -ProjectRoot $scratch -ChangedRequirementIds AUTH-01-ACCESS
    $byId = @{}
    foreach ($row in $impact.features) { $byId[$row.featureId] = $row }
    if ($byId['AUTH-01'].impact -cne 'direct' -or $byId['PROD-03'].impact -cne 'dependency' -or
        'AUTH-01-ACCESS-PI1' -cnotin $byId['PROD-03'].affectedPropertyIntents) {
        throw 'Expected authoritative owner and transitive consumer impact'
    }
    'Feature context registry independence, canonical output, rehashed view rejection, supported scopes and impact passed.'
} finally {
    $target = [IO.Path]::GetFullPath($scratch)
    if ([IO.Path]::GetDirectoryName($target) -eq [IO.Path]::GetTempPath().TrimEnd([IO.Path]::DirectorySeparatorChar) -and
        [IO.Path]::GetFileName($target) -like 'context-regression-*') { Remove-Item -LiteralPath $target -Recurse -Force }
}
