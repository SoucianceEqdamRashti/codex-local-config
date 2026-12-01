#requires -Version 7.4
param([string]$ReportPath)
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) "test-design-$([guid]::NewGuid())"
$null = New-Item -ItemType Directory -Path $root
try {
    $skills = (Resolve-Path "$PSScriptRoot/../..").Path
    Copy-Item "$skills/verification-governance/templates/coverage-policy.yaml" "$root/coverage-policy.yaml"
    Copy-Item "$skills/requirements-engineering/examples/authentication.json" "$root/requirements.json"
    Copy-Item "$PSScriptRoot/../examples/architecture.md" "$root/architecture.md"
    $planPath = "$root/plan.json"
    $plan = Get-Content "$PSScriptRoot/../examples/authentication-plan.json" -Raw | ConvertFrom-Json -AsHashtable
    $plan.inputs = & "$skills/verification-governance/scripts/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths coverage-policy.yaml,requirements.json,architecture.md | ConvertFrom-Json -AsHashtable
    $measure = "$PSScriptRoot/../scripts/Measure-TestDesign.ps1"
    function Save-Plan { $plan | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $planPath }
    Save-Plan
    $report = & $measure -ProjectRoot $root -Plan $planPath
    if ($report.status -ne 'pending' -or $report.metrics.requirementsCoverage.covered -ne 7 -or
        $report.metrics['feasibleCombinatorialCoverage/credentials'].total -ne 3 -or
        $report.metrics['feasibleCombinatorialCoverage/credentials'].covered -ne 3) { throw 'Unexpected report' }
    $json = ConvertTo-Json -InputObject $report -Depth 100
    if (-not (Test-Json -Json $json -SchemaFile "$PSScriptRoot/../schemas/coverage-report.schema.json")) { throw 'Invalid report schema' }
    if ($ReportPath) { $json | Set-Content -LiteralPath $ReportPath }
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
    $mapped = & $adapter -ProjectRoot $root -Plan 'plan.json' -Mapping 'mapping.json'
    if ($mapped.RequiredIds.Count -ne $mapping.obligations.Count) { throw 'Executable inventory did not preserve the design denominator.' }
    $mapping.obligations = @($mapping.obligations | Select-Object -Skip 1)
    $mapping | ConvertTo-Json -Depth 50 | Set-Content -LiteralPath $mappingPath
    try {
        $null = & $adapter -ProjectRoot $root -Plan 'plan.json' -Mapping 'mapping.json'
        throw 'Accepted an incomplete executable mapping'
    } catch { if ($_ -notlike '*Missing executable obligations*') { throw } }

    $suggestions = & $measure -ProjectRoot $root -Plan $planPath -SuggestRows
    if ($suggestions.credentials.Count -ne 0) { throw 'Expected no suggestions for complete coverage' }
    $original = Get-Content $planPath -Raw
    foreach ($case in @(
        @{message='Duplicate ID'; change={ $plan.obligations+=@($plan.obligations[0]) }},
        @{message='Unknown target'; change={ $plan.obligations[0].record.targets=@('UNKNOWN') }},
        @{message='Stale artifact'; change={ $plan.inputs['architecture.md']='0'*64 }},
        @{message='Unknown factor'; change={ $plan.domains[0].forbidden=@(@{unknown='no'}) }},
        @{message='Infeasible row'; change={ $plan.obligations[0].record.assignment.credential='invalid' }}
    )) {
        $plan = ConvertFrom-Json -InputObject $original -AsHashtable
        & $case.change
        Save-Plan
        try { & $measure -ProjectRoot $root -Plan $planPath | Out-Null; throw 'Accepted invalid plan' }
        catch { if ($_ -notlike "*$($case.message)*") { throw } }
    }
    $plan = ConvertFrom-Json -InputObject $original -AsHashtable
    $plan.obligations[0].record.Remove('assignment')
    $plan.obligations[0].record.Remove('domainId')
    Save-Plan
    $suggestions = & $measure -ProjectRoot $root -Plan $planPath -SuggestRows
    if ($suggestions.credentials.Count -ne 1 -or $suggestions.credentials[0].credential -cne 'missing') { throw 'Expected only the missing feasible assignment' }
    $plan = ConvertFrom-Json -InputObject $original -AsHashtable
    $plan.improvementIteration = 5
    $plan.obligations = @($plan.obligations | Where-Object { $_.record.id -notin 'TEST-AUTH-DENIAL','MUT-AUTH-DENIAL' })
    Save-Plan
    $report = & $measure -ProjectRoot $root -Plan $planPath
    if ($report.status -ne 'blocked' -or $report.metrics.requirementsCoverage.uncovered -cnotcontains 'AUTH-DENIAL') { throw 'Expected blocked design and uncovered requirement' }
    $plan = ConvertFrom-Json -InputObject $original -AsHashtable
    $inventory = @{
        schemaVersion=1;inputs=$plan.inputs
        targets=@($plan.targets | Where-Object id -CEQ 'AUTH-DENIAL-P1')
    }
    $inventory | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath "$root/inventory.json"
    $record = Get-Content "$skills/verification-governance/templates/verification-evidence.json" -Raw | ConvertFrom-Json -AsHashtable
    $record.inputs = & "$skills/verification-governance/scripts/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths coverage-policy.yaml,requirements.json,architecture.md,inventory.json | ConvertFrom-Json -AsHashtable
    $record.phase = 'formal-verification'
    $record | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath "$root/verification.json"
    $record.phase = 'formal-mutation'
    $record | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath "$root/mutation.json"
    $plan.modelInputs = @(@{manifest='inventory.json'; verification='verification.json'; mutation='mutation.json'; dependencies=@('architecture.md')})
    $plan.inputs = & "$skills/verification-governance/scripts/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths coverage-policy.yaml,requirements.json,architecture.md,inventory.json,verification.json,mutation.json | ConvertFrom-Json -AsHashtable
    Save-Plan
    $report = & $measure -ProjectRoot $root -Plan $planPath
    if ($report.status -cne 'pending' -or @($report.limitations | Where-Object { $_ -like 'Model evidence is pending:*' }).Count -ne 2) {
        throw 'Expected pending formal evidence'
    }
    $plan.modelInputs[0].mutation = 'verification.json'
    Save-Plan
    try {
        $null = & $measure -ProjectRoot $root -Plan $planPath
        throw 'Accepted verification evidence as mutation evidence'
    } catch { if ($_ -notlike '*Wrong model evidence phase*') { throw } }
    'Test design regressions passed'
} finally {
    foreach ($name in 'plan.json','requirements.json','coverage-policy.yaml','architecture.md','inventory.json','verification.json','mutation.json','mapping.json') {
        Remove-Item -LiteralPath "$root/$name" -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $root
}
