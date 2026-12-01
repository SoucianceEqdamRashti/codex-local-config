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
    })
}
$inputs = [ordered]@{}
foreach ($path in @($Plan,$Mapping) + $ReplayBundles) { $inputs[$path] = Get-Hash $ProjectRoot $path }
foreach ($path in $planData.inputs.Keys) { $inputs[$path] = $planData.inputs[$path] }
foreach ($bundle in $ReplayBundles) {
    $file = Resolve-Artifact $ProjectRoot $bundle
    $result = & "$skills/model-trace-replay/scripts/Test-Replay.ps1" -ProjectRoot $ProjectRoot -Bundle $file
    if ($result.illustrative -and -not $map.fixture) { throw "Illustrative replay in project mapping: $bundle" }
    if ($result.status -cne 'ready-for-test-design') { throw "Replay requires a separate reviewed disposition: $bundle" }
    $record = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable
    foreach ($path in $record.inputs.Keys) { $inputs[$path] = $record.inputs[$path] }
    $expected.Add($result.obligation.id, @{
        requirementIds=@($result.obligation.requirements)
        invariantIds=@($result.obligation.properties | Where-Object { $_ -cin $invariantTargets })
    })
}

$seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($row in $map.obligations) {
    if (-not $seen.Add($row.id) -or -not $expected.ContainsKey($row.id)) { throw "Unexpected or duplicate obligation mapping: $($row.id)" }
    foreach ($key in 'requirementIds','invariantIds') {
        $actual = @($row[$key])
        $reference = @($expected[$row.id][$key])
        if ($actual.Count -ne $reference.Count -or @($actual | Where-Object { $_ -cnotin $reference }).Count) {
            throw "Inconsistent $key for obligation $($row.id)"
        }
    }
}
$missing = @($expected.Keys | Where-Object { -not $seen.Contains($_) })
if ($missing.Count) { throw "Missing executable obligations: $($missing -join ', ')" }
Assert-Hashes $inputs $ProjectRoot @($Plan,$Mapping,'coverage-policy.yaml')
[pscustomobject]@{ RequiredIds=@($expected.Keys | Sort-Object -CaseSensitive); Inputs=$inputs }

