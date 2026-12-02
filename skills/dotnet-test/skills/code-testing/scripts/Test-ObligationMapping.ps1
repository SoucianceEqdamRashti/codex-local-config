#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$Plan,
    [Parameter(Mandatory)][string]$Mapping,
    [string[]]$ReplayBundles=@()
)
$skills = "$PSScriptRoot/../../../.."
. "$skills/verification-governance/scripts/Common.ps1"
$planPath = Resolve-Artifact $ProjectRoot $Plan
$mappingPath = Resolve-Artifact $ProjectRoot $Mapping
$design = & "$skills/model-based-test-design/scripts/Measure-TestDesign.ps1" -ProjectRoot $ProjectRoot -Plan $planPath
$planData = Get-Content -LiteralPath $planPath -Raw | ConvertFrom-Json -AsHashtable
if (-not $planData.illustrative -and $design.status -cne 'passed') { throw "Design is not passed: $($design.status)" }
$json = Get-Content -LiteralPath $mappingPath -Raw
if (-not (Test-Json -Json $json -SchemaFile "$PSScriptRoot/../schemas/obligation-map.schema.json")) { throw 'Invalid obligation mapping.' }
$map = ConvertFrom-Json -InputObject $json -AsHashtable
if ($map.fixture -ne $planData.illustrative) { throw 'Mapping and design provenance differ.' }

$expected = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$invariantTargets = @($planData.targets | Where-Object kind -CEQ 'invariant' | ForEach-Object id)
foreach ($item in $planData.obligations) {
    if ($item.kind -ceq 'mutation-obligation') { continue }
    $record = $item.record
    $expected.Add($record.id, @{
        requirementIds=@($record.requirements)
        invariantIds=@($record.targets | Where-Object { $_ -cin $invariantTargets })
        risk=$record.risk
    })
}
$inputs = [ordered]@{}
function Add-InputHash([string]$Path,[string]$Hash) {
    if ($inputs.Contains($Path) -and $inputs[$Path] -cne $Hash) { throw "Conflicting input hash: $Path" }
    $inputs[$Path] = $Hash
}
function Assert-ObligationIds($Actual,$Reference,[string]$Message) {
    foreach ($key in 'requirementIds','invariantIds') {
        $left = @($Actual[$key])
        $right = @($Reference[$key])
        if ($left.Count -ne $right.Count -or @($left | Where-Object { $_ -cnotin $right }).Count) {
            throw "$Message (${key})"
        }
    }
}
foreach ($path in @($Plan,$Mapping) + $ReplayBundles) { Add-InputHash $path (Get-Hash $ProjectRoot $path) }
foreach ($path in $planData.inputs.Keys) { Add-InputHash $path $planData.inputs[$path] }
$replays = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$sharedIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$pinnedIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($bundle in $ReplayBundles) {
    $file = Resolve-Artifact $ProjectRoot $bundle
    $result = & "$skills/model-trace-replay/scripts/Test-Replay.ps1" -ProjectRoot $ProjectRoot -Bundle $file
    if ($result.illustrative -and -not $map.fixture) { throw "Illustrative replay in project mapping: $bundle" }
    if ($result.status -cne 'ready-for-test-design') { throw "Replay requires a separate reviewed disposition: $bundle" }
    $rawBundle = Get-Content -LiteralPath $file -Raw
    $record = ConvertFrom-Json -InputObject $rawBundle -AsHashtable
    foreach ($path in $record.inputs.Keys) { Add-InputHash $path $record.inputs[$path] }
    $id = $result.obligation.id
    if ($planData.inputs.Contains($bundle)) { $null = $pinnedIds.Add($id) }
    $replay = [Text.Json.Nodes.JsonNode]::Parse($rawBundle)
    if ($replays.ContainsKey($id)) {
        if (-not [Text.Json.Nodes.JsonNode]::DeepEquals($replays[$id],$replay)) { throw "Conflicting replay obligation: $id" }
        continue
    }
    $replays.Add($id,$replay)
    $projection = @{
        requirementIds=@($result.obligation.requirements)
        invariantIds=@($result.obligation.properties | Where-Object { $_ -cin $invariantTargets })
        risk=$result.obligation.risk
    }
    if ($expected.ContainsKey($id)) {
        Assert-ObligationIds $projection $expected[$id] "Conflicting replay obligation: $id"
        if ($projection.risk -cne $expected[$id].risk) { throw "Conflicting replay obligation risk: $id" }
        $null = $sharedIds.Add($id)
    } else {
        $expected.Add($id,$projection)
    }
}
foreach ($id in $sharedIds) {
    if (-not $pinnedIds.Contains($id)) { throw "Replay obligation $id is not pinned by the test plan." }
}

$seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($row in $map.obligations) {
    if (-not $seen.Add($row.id) -or -not $expected.ContainsKey($row.id)) { throw "Unexpected or duplicate obligation mapping: $($row.id)" }
    Assert-ObligationIds $row $expected[$row.id] "Inconsistent targets for obligation $($row.id)"
}
$missing = @($expected.Keys | Where-Object { -not $seen.Contains($_) })
if ($missing.Count) { throw "Missing executable obligations: $($missing -join ', ')" }
Assert-Hashes $inputs $ProjectRoot @($Plan,$Mapping,'coverage-policy.yaml')
[pscustomobject]@{ RequiredIds=@($expected.Keys | Sort-Object -CaseSensitive); Inputs=$inputs }

