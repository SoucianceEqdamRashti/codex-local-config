#requires -Version 7.4
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) "test-design-$([guid]::NewGuid())"
$null = New-Item -ItemType Directory -Path $root
try {
    $skills = (Resolve-Path "$PSScriptRoot/../../../..").Path
    Copy-Item "$skills/verification-governance/templates/coverage-policy.yaml" "$root/coverage-policy.yaml"
    Copy-Item "$skills/requirements-engineering/examples/authentication.json" "$root/requirements.json"
    Copy-Item "$skills/model-based-test-design/examples/architecture.md" "$root/architecture.md"
    $planPath = "$root/plan.json"
    $plan = Get-Content "$skills/model-based-test-design/examples/authentication-plan.json" -Raw | ConvertFrom-Json -AsHashtable
    $plan.inputs = & "$skills/verification-governance/scripts/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths coverage-policy.yaml,requirements.json,architecture.md | ConvertFrom-Json -AsHashtable
    function Save-Plan { $plan | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $planPath }
    $invariantIds = @($plan.targets | Where-Object kind -CEQ 'invariant' | ForEach-Object id)
    $mapping = @{
        schemaVersion=1; fixture=$true
        obligations=@(foreach ($item in $plan.obligations) {
            if ($item.kind -ceq 'mutation-obligation') { continue }
            @{
                id=$item.record.id; requirementIds=$item.record.requirements
                invariantIds=@($item.record.targets | Where-Object { $_ -cin $invariantIds })
                className='AuthenticationFixture'; method=$item.record.id.Replace('-','_')
            }
        })
    }
    $mappingPath = "$root/mapping.json"
    $mapping | ConvertTo-Json -Depth 50 | Set-Content -LiteralPath $mappingPath
    $adapter = "$skills/dotnet-test/skills/code-testing/scripts/Test-ObligationMapping.ps1"
    Copy-Item "$skills/model-trace-replay/examples/model-fixture.md" $root
    Copy-Item "$skills/model-trace-replay/examples/authentication.trace.json" $root
    $bundle = Get-Content "$skills/model-trace-replay/examples/authentication.json" -Raw | ConvertFrom-Json -AsHashtable
    $entry = $mapping.obligations[0]
    $bundle.obligation.id = $entry.id
    $bundle.obligation.requirements = $bundle.requirements = $entry.requirementIds
    $bundle.obligation.properties = $bundle.properties = $entry.invariantIds
    $bundle.inputs = & "$skills/verification-governance/scripts/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths $bundle.modelSource,$bundle.tracePath | ConvertFrom-Json -AsHashtable
    $bundle | ConvertTo-Json -Depth 100 | Set-Content "$root/bundle.json"
    $plan.inputs['bundle.json'] = (Get-FileHash "$root/bundle.json").Hash.ToLowerInvariant()
    Save-Plan
    $mapped = & $adapter -ProjectRoot $root -Plan 'plan.json' -Mapping 'mapping.json' -ReplayBundles 'bundle.json'
    if ($mapped.RequiredIds.Count -ne $mapping.obligations.Count -or
        $mapped.Inputs['bundle.json'] -cne $plan.inputs['bundle.json']) { throw 'Duplicate replay lost obligation identity or provenance.' }

    $bundle | ConvertTo-Json -Depth 100 -Compress | Set-Content "$root/duplicate.json"
    $mapped = & $adapter -ProjectRoot $root -Plan 'plan.json' -Mapping 'mapping.json' -ReplayBundles 'duplicate.json','bundle.json'
    if ($mapped.RequiredIds.Count -ne $mapping.obligations.Count -or
        -not $mapped.Inputs.Contains('duplicate.json')) { throw 'Equivalent replay references were not retained.' }

    $bundle.obligation.assertions[0].expected = 'A different observable outcome'
    $bundle | ConvertTo-Json -Depth 100 | Set-Content "$root/duplicate.json"
    try {
        $null = & $adapter -ProjectRoot $root -Plan 'plan.json' -Mapping 'mapping.json' -ReplayBundles 'bundle.json','duplicate.json'
        throw 'Accepted different assertions under the same obligation ID.'
    } catch { if ($_ -notlike '*Conflicting replay obligation*') { throw } }

    $bundle = Get-Content "$root/bundle.json" -Raw | ConvertFrom-Json -AsHashtable
    $bundle.obligation.risk = 'low'
    $bundle | ConvertTo-Json -Depth 100 | Set-Content "$root/bundle.json"
    $plan.inputs['bundle.json'] = (Get-FileHash "$root/bundle.json").Hash.ToLowerInvariant()
    Save-Plan
    try {
        $null = & $adapter -ProjectRoot $root -Plan 'plan.json' -Mapping 'mapping.json' -ReplayBundles 'bundle.json'
        throw 'Accepted different risks under the same obligation ID.'
    } catch { if ($_ -notlike '*Conflicting replay obligation risk*') { throw } }

    $bundle.obligation.risk = $plan.obligations[0].record.risk
    $bundle | ConvertTo-Json -Depth 100 | Set-Content "$root/bundle.json"
    $plan.inputs.Remove('bundle.json')
    Save-Plan
    try {
        $null = & $adapter -ProjectRoot $root -Plan 'plan.json' -Mapping 'mapping.json' -ReplayBundles 'bundle.json'
        throw 'Accepted an unpinned plan and replay duplicate.'
    } catch { if ($_ -notlike '*not pinned by the test plan*') { throw } }
} finally {
    if ((Resolve-Path -LiteralPath $root).Path.StartsWith((Join-Path ([IO.Path]::GetTempPath()) 'test-design-'), [StringComparison]::OrdinalIgnoreCase)) { Remove-Item -LiteralPath $root -Force -Recurse }
}
'Replay obligation mapping regressions passed'
