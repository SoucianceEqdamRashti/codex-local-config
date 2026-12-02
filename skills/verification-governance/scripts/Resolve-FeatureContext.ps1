#requires -Version 7.4
param([Parameter(Mandatory)][string]$ProjectRoot,[Parameter(Mandatory)][string]$FeatureId,[switch]$WriteArtifacts,[ValidateSet(1,2)][int]$ContextVersion=2,[switch]$IncludeView)
. "$PSScriptRoot/Common.ps1"
$indexPath = 'engineering/feature-index.json'
$index = Read-Record (Resolve-Artifact $ProjectRoot $indexPath) 'feature-index.schema.json'
$features = @{}; $owners = @{}; $docs = @{}; $paths = @{}
$activeRequirements = @{}; $ownerFeatures = @{}; $ownerScopes = @{}
function ConvertTo-ArtifactJson($Value) {
    (ConvertTo-Json -InputObject $Value -Depth 100).Replace("`r`n", "`n") + "`n"
}
function Register-Requirements($path) {
    if ($docs.ContainsKey($path)) { return }
    $file = Resolve-Artifact $ProjectRoot $path
    $doc = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable
    if ($doc.schemaVersion -ne 2 -or $doc.illustrative) { throw "Expected real v2 requirements: $path" }
    $null = & "$PSScriptRoot/../../requirements-engineering/scripts/Test-Requirements.ps1" -Path $file -ProjectRoot $ProjectRoot
    foreach ($record in @($doc.requirements) + @($doc.retiredRequirements)) {
        if ($owners.ContainsKey($record.id)) { throw "Duplicate requirement ownership: $($record.id)" }
        $owners[$record.id] = $path
    }
    foreach ($record in $doc.requirements) { $activeRequirements[$record.id] = $record }
    $docs[$path] = $doc
}
foreach ($id in $index.features.Keys) {
    $p = $index.features[$id]
    if ($p -cnotmatch '^engineering/features/[^/]+/feature\.json$') { throw "Invalid feature location: $p" }
    $f = Read-Record (Resolve-Artifact $ProjectRoot $p) 'feature.schema.json'
    if ($f.featureId -cne $id) { throw "Feature ID mismatch: $id" }
    $dir = $p.Substring(0,$p.LastIndexOf('/'))
    $features[$id] = $f; $paths[$id] = $dir
    if ($f.Contains('requirements')) {
        $requirementFile = "$dir/$($f.requirements)"
        Register-Requirements $requirementFile
        foreach ($record in $docs[$requirementFile].requirements) { $ownerFeatures[$record.id] = $id }
    }
    foreach ($s in $f.sharedRequirements) {
        if ($s -cnotmatch '^engineering/shared/') { throw "Invalid shared requirement: $s" }
        Register-Requirements $s
    }
}
foreach ($id in $features.Keys) {
    $manifest = $features[$id]
    if (!$manifest.Contains('requirementScopes')) { continue }
    foreach ($item in $manifest.requirementScopes) {
        $key = $item.requirementId
        if (!$ownerFeatures.ContainsKey($key) -or $ownerFeatures[$key] -cne $id) { throw "Scope permission must come from the authoritative feature: $key" }
        if ($ownerScopes.ContainsKey($key)) { throw "Duplicate scope permission: $key" }
        $record = $activeRequirements[$key]
        if ($item.scope -cne 'consumer' -and ($record.risk.level -ceq 'critical' -or 'security' -cin $record.formalVerification.drivers)) {
            throw "Mandatory requirement remains consumer-scoped: $key"
        }
        $ownerScopes[$key] = $item.scope
    }
}
$active = @{}; $done = @{}; $ordered = [Collections.Generic.List[string]]::new()
function Visit($id) {
    if (!$features.ContainsKey($id)) { throw "Unknown dependency: $id" }
    if ($active.ContainsKey($id)) { throw "Circular dependency: $id" }
    if ($done.ContainsKey($id)) { return }
    $active[$id] = $true
    foreach ($dep in $features[$id].dependencies) { Visit $dep }
    $active.Remove($id); $done[$id] = $true; $ordered.Add($id)
}
foreach ($id in $features.Keys) { Visit $id }
$done.Clear(); $ordered.Clear(); Visit $FeatureId
$inputs = [ordered]@{}; $reqPaths = [Collections.Generic.List[string]]::new(); $architecture = [Collections.Generic.List[string]]::new()
function Add-Input($p) { $inputs[$p] = Get-Hash $ProjectRoot $p }
if ($ContextVersion -eq 1) { Add-Input $indexPath }
Add-Input 'coverage-policy.yaml'
$manifestPaths = [ordered]@{}
$dependencyGraph = [ordered]@{}
$models = [Collections.Generic.List[string]]::new()
$evidence = [Collections.Generic.List[string]]::new()
foreach ($id in $ordered) {
    $f = $features[$id]; $dir = $paths[$id]; Add-Input $index.features[$id]
    $manifestPaths[$id] = $index.features[$id]
    $dependencyGraph[$id] = @($f.dependencies)
    if ($ContextVersion -eq 1 -and ($f.Contains('requirementScopes') -or $f.Contains('inheritedRequirementScopes') -or
                                      $f.Contains('modelArtifacts') -or $f.Contains('evidenceArtifacts'))) {
        throw 'Extended manifests require feature context v2'
    }
    if ($f.status -eq 'retired') { throw "Retired feature in context: $id" }
    if ($f.Contains('requirements')) { $p = "$dir/$($f.requirements)"; if (!$reqPaths.Contains($p)) { $reqPaths.Add($p) } }
    if ($f.Contains('architecture')) { $p = "$dir/$($f.architecture)"; Add-Input $p; $architecture.Add($p) }
    foreach ($p in $f.sharedRequirements) { if (!$reqPaths.Contains($p)) { $reqPaths.Add($p) } }
    if ($f.Contains('modelArtifacts')) { foreach ($path in $f.modelArtifacts) { Add-Input "$dir/$path"; $models.Add("$dir/$path") } }
    if ($f.Contains('evidenceArtifacts')) {
        foreach ($path in $f.evidenceArtifacts) {
            $fullPath = "$dir/$path"
            if ($fullPath -notmatch '^[^/\:]+(?:/[^/\:]+)*$' -or ($fullPath.Split('/') | Where-Object { $_ -in '.', '..' })) {
                throw "Invalid evidence reference: $fullPath"
            }
            $evidence.Add($fullPath)
        }
    }
    foreach ($p in $f.sharedArtifacts) { if ($p -cnotmatch '^engineering/shared/') { throw "Invalid shared artifact: $p" }; Add-Input $p }
}
if (!$reqPaths.Count) { throw 'No applicable requirements' }
$requirements = @(); $retired = @(); $questions = @(); $sources = @(); $policy = $null; $ready = 'ready'; $ownerMap = [ordered]@{}
foreach ($p in $reqPaths) {
    Add-Input $p; $d = $docs[$p]
    if ($d.readiness -eq 'needs-clarification') { $ready = 'needs-clarification' } elseif ($d.readiness -eq 'draft' -and $ready -eq 'ready') { $ready = 'draft' }
    if ($null -eq $policy -or $policy.status -eq 'not-applicable') { $policy = $d.coveragePolicy }
    elseif ($d.coveragePolicy.status -ne 'not-applicable' -and ($policy.status -cne $d.coveragePolicy.status -or $policy.sha256 -cne $d.coveragePolicy.sha256)) { throw 'Inconsistent source policy references' }
    $requirements += @($d.requirements); $retired += @($d.retiredRequirements); $questions += @($d.openQuestions); $sources += @($d.sourceRefs)
    foreach ($item in $d.requirements) { $ownerMap[$item.id] = $p }
}
$responsibilities = [ordered]@{}
function Get-InheritedRequirements($id) {
    $inherited = @{}
    $manifest = $features[$id]
    $localPath = if ($manifest.Contains('requirements')) { "$($paths[$id])/$($manifest.requirements)" }
    $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $pending = [Collections.Generic.Stack[string]]::new()
    $pending.Push($id)
    while ($pending.Count) {
        $dependency = $pending.Pop()
        if (!$visited.Add($dependency)) { continue }
        $d = $features[$dependency]
        foreach ($parentId in $d.dependencies) { $pending.Push($parentId) }
        $candidates = @($d.sharedRequirements)
        if ($dependency -cne $id -and $d.Contains('requirements')) { $candidates += "$($paths[$dependency])/$($d.requirements)" }
        foreach ($path in $candidates) {
            if ($path -ceq $localPath) { continue }
            foreach ($record in $docs[$path].requirements) { $inherited[$record.id] = $true }
        }
    }
    $inherited
}
foreach ($id in $ordered) {
    $manifest = $features[$id]
    $assigned = @{}
    if ($manifest.Contains('inheritedRequirementScopes')) {
        $inherited = Get-InheritedRequirements $id
        foreach ($item in $manifest.inheritedRequirementScopes) {
            $key = $item.requirementId
            if (!$inherited.ContainsKey($key)) { throw "Unknown inherited requirement for ${id}: $key" }
            if ($assigned.ContainsKey($key)) { throw "Duplicate inherited requirement scope: $key" }
            if ($item.scope -cne 'consumer' -and (!$ownerScopes.ContainsKey($key) -or $ownerScopes[$key] -cne $item.scope)) {
                throw "Inherited scope is not authorized by owner: $key"
            }
            $assigned[$key] = $item
        }
        foreach ($key in $inherited.Keys) {
            if (!$assigned.ContainsKey($key)) { throw "Selective references omit inherited requirement: $key" }
        }
    }
    if ($id -ceq $FeatureId) {
        foreach ($record in $requirements) {
            $key = $record.id
            $ownerFeature = if ($ownerFeatures.ContainsKey($key)) { $ownerFeatures[$key] }
            $scope = 'consumer'
            $rationale = $null
            if ($assigned.ContainsKey($key)) { $scope = $assigned[$key].scope; $rationale = $assigned[$key].rationale }
            $responsibilities[$key] = [ordered]@{scope=$scope;ownerFeatureId=$ownerFeature;ownerPath=$ownerMap[$key];rationale=$rationale}
        }
    }
}
$sortedSources = [string[]]@($sources | Select-Object -Unique)
if ($ContextVersion -eq 1) { $sortedSources = @($sources | Sort-Object -Unique) }
else { [Array]::Sort($sortedSources, [StringComparer]::Ordinal) }
$view = [ordered]@{schemaVersion=2;title="Resolved requirements: $FeatureId";readiness=$ready;sourceRefs=@($sortedSources);coveragePolicy=$policy;requirements=$requirements;openQuestions=$questions;illustrative=$false;retiredRequirements=$retired}
$base = "$($paths[$FeatureId])/resolved"; $viewPath = "$base/requirements.json"; $contextPath = "$base/feature-context.json"
$context = [ordered]@{schemaVersion=$ContextVersion;featureId=$FeatureId;features=@($ordered.ToArray());requirementsPath=$viewPath;architecturePaths=@($architecture.ToArray());requirementOwners=$ownerMap;inputs=$inputs}
if ($ContextVersion -eq 2) {
    $context['directDependencies'] = @($features[$FeatureId].dependencies)
    $context['dependencyGraph'] = $dependencyGraph
    $context['featureManifests'] = $manifestPaths
    $context['requirementResponsibilities'] = $responsibilities
    $context['modelPaths'] = @($models.ToArray())
    $context['evidencePaths'] = @($evidence.ToArray())
    $context['policyPath'] = 'coverage-policy.yaml'
}
$viewJson = ConvertTo-ArtifactJson $view
$encoder = [Text.UTF8Encoding]::new($false)
$context['requirementsSha256'] = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($encoder.GetBytes($viewJson))).ToLowerInvariant()
if ($WriteArtifacts) {
    $out = Join-Path $ProjectRoot $base
    if (Test-Path -LiteralPath $out) { if ((Get-Item -LiteralPath $out -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unsafe resolved directory' } }
    else { $null = New-Item -ItemType Directory -Path $out }
    foreach ($name in 'requirements.json','feature-context.json') { if (Test-Path -LiteralPath (Join-Path $out $name)) { $null = Resolve-Artifact $ProjectRoot "$base/$name" } }
    [IO.File]::WriteAllText((Join-Path $ProjectRoot $viewPath), $viewJson, $encoder)
    $null = & "$PSScriptRoot/../../requirements-engineering/scripts/Test-Requirements.ps1" -Path (Join-Path $ProjectRoot $viewPath) -ProjectRoot $ProjectRoot
    [IO.File]::WriteAllText((Join-Path $ProjectRoot $contextPath), (ConvertTo-ArtifactJson $context), $encoder)
}
if ($IncludeView) { ConvertTo-ArtifactJson ([ordered]@{context=$context;requirements=$view}) }
else { ConvertTo-ArtifactJson $context }
