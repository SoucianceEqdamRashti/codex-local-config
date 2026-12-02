#requires -Version 7.4
param([Parameter(Mandatory)][string]$ObservedFixture)
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) "native-recovery-$([guid]::NewGuid())"
$null = New-Item -ItemType Directory -Path $root
$governance = "$PSScriptRoot/../../../../verification-governance"
$measure = "$PSScriptRoot/../scripts/Measure-StrykerMutation.ps1"
$aggregate = "$PSScriptRoot/../scripts/Measure-MutationCampaigns.ps1"
. "$PSScriptRoot/../scripts/SupplementalMutationEvidence.ps1"

function Save([string]$Path, $Value) {
    $Value | ConvertTo-Json -Depth 40 | Set-Content -LiteralPath "$root/$Path"
}
function Get-Inputs([string[]]$Paths) {
    $inputs = @{}
    foreach ($path in $Paths) { $inputs[$path] = (Get-FileHash -LiteralPath "$root/$path").Hash.ToLowerInvariant() }
    $inputs
}
function Require-Rejection([scriptblock]$Action, [string]$Fragment) {
    try { & $Action | Out-Null } catch {
        if ($_.Exception.Message -like "*$Fragment*") { return }
        throw
    }
    throw "Accepted malformed evidence expected to fail with $Fragment"
}
function New-Execution($Inputs, $ToolVersions, $Command, $Log, $Gate, $Phase, $Status, [int]$ExitCode = 0) {
    @{
        schemaVersion=1; producer='fixture-campaign'; phase=$Phase; inputs=$Inputs
        assumptions=@(); limitations=@(); blockers=@(); status=$Status
        toolVersions=$ToolVersions
        commands=@(@{command=$Command;exitCode=$ExitCode;logPath=$Log})
        gates=@(@{id=$Gate;status=$Status;reason='Observed xUnit and Stryker output from isolated fixture'})
    }
}
function Read-FixtureJson([string]$Path) {
    Get-Content -Raw -LiteralPath "$root/$Path" | ConvertFrom-Json -AsHashtable
}

try {
    $frozen = @('Target/Arithmetic.cs','Target/Target.csproj','Probe.Tests/Probe.Tests.csproj','Probe.Tests/Fixture.cs',
        'Probe.Tests/testconfig.json','global.json','environment.txt','compiler.txt','runtimes.txt','sdk.txt','stryker.sha256')
    $outputs = @('Probe.Tests/primary.json','Probe.Tests/recovery.json','green.log','primary.log','recovery.log','primary.exit','recovery.exit',
        'primary.command','recovery.command','primary/reports/mutation-report.json','recovery/reports/mutation-report.json')
    foreach ($path in ($frozen + $outputs)) {
        $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent "$root/$path")
        Copy-Item -LiteralPath (Join-Path $ObservedFixture $path) -Destination "$root/$path"
    }
    foreach ($name in 'primary','recovery') {
        Copy-Item -LiteralPath "$root/$name/reports/mutation-report.json" -Destination "$root/$name-report.json"
    }
    (Get-Content "$governance/templates/coverage-policy.yaml" -Raw).
        Replace('status: pending', 'status: approved').Replace('approvedBy: null', 'approvedBy: synthetic-fixture') |
        Set-Content "$root/coverage-policy.yaml"

    $sourcePath = 'Target/Arithmetic.cs'
    $testProject = 'Probe.Tests/Probe.Tests.csproj'
    $testSource = 'Probe.Tests/Fixture.cs'
    $versions = @{
        stryker='5.2.0'
        sdk=(Get-Content "$root/sdk.txt" -Raw).Trim()
        compiler=(Get-Content "$root/compiler.txt" -Raw).Trim()
        runtime=(Get-Content "$root/runtimes.txt" | Where-Object { $_ -match '^Microsoft\.NETCore\.App 10\.' } | Select-Object -First 1).Split(' ')[1]
        runner='xUnit.net v3 Microsoft.Testing.Platform v1 Runner v3.2.2'
    }
    Save environment.json @{schemaVersion=1;platform='linux-x64';dependencyInputs=(Get-Inputs $frozen)}
    $greenInputs = Get-Inputs (@('coverage-policy.yaml','green.log','environment.json')+$frozen)
    Save green.json (New-Execution $greenInputs @{dotnet=$versions.sdk} "dotnet run --no-restore -- --filter-method 'Probe.Fixture.Rows'" 'green.log' 'REQUIRED-TESTS' 'implementation-test' 'passed')

    $campaigns = foreach ($name in 'primary','recovery') {
        @{
            id=$name;kind=if ($name -eq 'primary') {'acceptance'} else {'recovery'}
            scope=@($sourcePath);testProjects=@($testProject);testSources=@($testSource)
            productionRoot='Target';testBoundary='unit';configuration="Probe.Tests/$name.json"
            coverageAnalysis='perTest';runner='mtp';toolVersion='5.2.0';parallelism=1;budgetSeconds=120
            command=(Get-Content "$root/$name.command" -Raw).Trim()
        }
    }
    $primaryReport = Read-FixtureJson 'primary-report.json'
    $recoveryReport = Read-FixtureJson 'recovery-report.json'
    $primaryFile = @($primaryReport.files.Keys | Where-Object { $_.EndsWith('/Target/Arithmetic.cs') })[0]
    $recoveryFile = @($recoveryReport.files.Keys | Where-Object { $_.EndsWith('/Target/Arithmetic.cs') })[0]
    $target = @($recoveryReport.files[$recoveryFile].mutants | Where-Object status -CEQ 'Killed')
    if ($target.Count -ne 1) { throw 'Fixture requires an actual single targeted native kill' }
    $target = $target[0]
    $targetRow = @{file=$sourcePath;location=$target.location;mutator=$target.mutatorName;replacement=$target.replacement}
    $artifact = Get-NativeCandidate $targetRow (Get-Inputs @($sourcePath))[$sourcePath] $recoveryReport.files[$recoveryFile].source
    $identity = Get-TextDigest (ConvertTo-Json -InputObject $artifact -Depth 8 -Compress)
    $campaigns[1].candidateIdentities = @($identity)
    $primaryTarget = @($primaryReport.files[$primaryFile].mutants | Where-Object id -CEQ $target.id)[0]
    if ($primaryTarget.status -cne 'Ignored' -or $primaryTarget.statusReason -cnotmatch 'block already covered') {
        throw 'Fixture did not reproduce primary block heuristic'
    }
    $plan = @{
        schemaVersion=1;acceptanceScope='NATIVE-RECOVERY-FIXTURE';productionScope=@($sourcePath);riskProfile='medium'
        inputs=Get-Inputs (@('coverage-policy.yaml','green.json','environment.json','Probe.Tests/primary.json','Probe.Tests/recovery.json')+$frozen)
        greenEvidence='green.json';greenGateId='REQUIRED-TESTS';recoveryEnvironment='environment.json'
        criticalObligations=@(@{id='RECOVER-BLOCK';file=$sourcePath;mutator=$target.mutatorName;replacement=$target.replacement
            location=$target.location;acceptedKillingTests=@('Probe.Fixture.Rows')})
        campaigns=@($campaigns)
    }

    function Save-Evidence {
        Save plan.json $plan
        foreach ($name in 'primary','recovery') {
            # The real capture is copied byte-for-byte before this synthetic negative variation rewrites it.
            $paths = @('plan.json',"$name-report.json","$name.log")
            if ($name -eq 'recovery') { $paths += @('primary-report.json','primary-execution.json') }
            $command = @($plan.campaigns | Where-Object id -CEQ $name)[0].command
            $code = [int](Get-Content "$root/$name.exit" -Raw).Trim()
            $execution = New-Execution (Get-Inputs (@($plan.inputs.Keys)+$paths)) $versions $command "$name.log" 'IMPLEMENTATION-MUTATION' 'implementation-mutation' 'pending' $code
            Save "$name-execution.json" $execution
        }
    }
    $entry = @{reportPath='recovery-report.json';executionPath='recovery-execution.json'}
    function Measure-Fixture {
        $arguments = @{ProjectRoot=$root;PlanPath='plan.json';CampaignId='primary';ReportPath='primary-report.json'
            ExecutionPath='primary-execution.json';RecoveryEvidence=@{recovery=$entry}}
        & $measure @arguments
    }
    Save-Evidence
    $observed = Measure-Fixture
    if ($observed.status -cne 'measured' -or $observed.nativeCandidateCounts.Ignored -ne 2 -or
        $observed.targetedKilled -ne 1 -or $observed.killed -ne 5 -or $observed.policyDenominator -ne 6 -or
        $observed.criticalObligations[0].status -cne 'detected') {
        throw "Expected one real targeted recovery on the unchanged six-candidate inventory: $($observed | ConvertTo-Json -Depth 8 -Compress)"
    }
    $result = & $aggregate -ProjectRoot $root -PlanPath plan.json -CampaignEvidence @{
        primary=@{reportPath='primary-report.json';executionPath='primary-execution.json'}; recovery=$entry
    }
    if ($result.status -cne 'passed' -or $result.campaigns.Count -ne 1) { throw 'Recovery must feed the primary score and must not become an acceptance campaign' }

    $recoveryOnly = & $aggregate -ProjectRoot $root -PlanPath plan.json -CampaignEvidence @{recovery=$entry}
    if ($recoveryOnly.status -cne 'pending') { throw 'Targeted-only evidence cannot establish acceptance' }
    Require-Rejection {
        & $measure -ProjectRoot $root -PlanPath plan.json -CampaignId recovery -ReportPath recovery-report.json -ExecutionPath recovery-execution.json
    } 'Unknown campaign'
    $target.id = '990'
    Save recovery-report.json $recoveryReport
    Save-Evidence
    $renumbered = Measure-Fixture
    if ($renumbered.targetedKilled -ne 1 -or $renumbered.policyDenominator -ne 6 -or
        $renumbered.mutants.Where({$_.candidateIdentity -ceq $identity})[0].id -ceq '990') {
        throw 'Renumbered recovery did not match the same primary identity'
    }
    $originalReplacement = $target.replacement
    $target.replacement = '{ }'
    Save recovery-report.json $recoveryReport
    Save-Evidence
    Require-Rejection { Measure-Fixture } 'Outside declared recovery selection'
    $target.replacement = $originalReplacement
    $other = @($recoveryReport.files[$recoveryFile].mutants | Where-Object { $_.status -ceq 'Ignored' })[0]
    $originalStatus = $other.status
    $other.status = 'Killed'
    Save recovery-report.json $recoveryReport
    Save-Evidence
    Require-Rejection { Measure-Fixture } 'Outside declared recovery selection'
    $other.status = $originalStatus
    $originalRows = $recoveryReport.files[$recoveryFile].mutants
    $duplicate = $target.Clone()
    $duplicate.id = $other.id
    $recoveryReport.files[$recoveryFile].mutants = @($originalRows | ForEach-Object {
        if ($_.id -ceq $other.id) { $duplicate } else { $_ }
    })
    Save recovery-report.json $recoveryReport
    Save-Evidence
    Require-Rejection { Measure-Fixture } 'Duplicate native candidate identity'
    $recoveryReport.files[$recoveryFile].mutants = $originalRows
    $originalTests = $target.killedBy
    $target.killedBy = @('unknown-test-id')
    Save recovery-report.json $recoveryReport
    Save-Evidence
    Require-Rejection { Measure-Fixture } 'known killing test'
    $target.killedBy = $originalTests
    Save recovery-report.json $recoveryReport

    $primaryTarget.status = 'Survived'
    Save primary-report.json $primaryReport
    Save-Evidence
    Require-Rejection { Measure-Fixture } 'Contradictory recovery disposition'
    $primaryTarget.status = 'Ignored'
    Save primary-report.json $primaryReport

    $secondary = $campaigns[1].Clone()
    $secondary.id = 'duplicate'
    $plan.campaigns = @($campaigns) + @($secondary)
    Save-Evidence
    Require-Rejection { Measure-Fixture } 'Duplicate planned recovery candidate'
    $plan.campaigns = @($campaigns)

    $config = Read-FixtureJson 'Probe.Tests/recovery.json'
    $config['stryker-config']['test-case-filter'] = 'DifferentTests'
    Save 'Probe.Tests/recovery.json' $config
    $plan.inputs['Probe.Tests/recovery.json'] = (Get-Inputs @('Probe.Tests/recovery.json'))['Probe.Tests/recovery.json']
    Save-Evidence
    Require-Rejection { Measure-Fixture } 'Recovery changes execution configuration'
    Copy-Item -LiteralPath (Join-Path $ObservedFixture 'Probe.Tests/recovery.json') -Destination "$root/Probe.Tests/recovery.json"
    $plan.inputs['Probe.Tests/recovery.json'] = (Get-Inputs @('Probe.Tests/recovery.json'))['Probe.Tests/recovery.json']
    Save-Evidence

    $recoveryExecution = Read-FixtureJson 'recovery-execution.json'
    $recoveryExecution.toolVersions.runtime = '99.0.0'
    Save recovery-execution.json $recoveryExecution
    Require-Rejection { Measure-Fixture } 'Recovery tool versions differ'
    Save-Evidence
    $blocked = Read-FixtureJson 'recovery-execution.json'
    $blocked.status = 'blocked'
    $blocked.blockers = @('Fixture infrastructure unavailable')
    Save recovery-execution.json $blocked
    Require-Rejection { Measure-Fixture } 'Targeted Stryker execution did not complete'
    Save-Evidence
    Add-Content -LiteralPath "$root/recovery-report.json" ' '
    Require-Rejection { Measure-Fixture } 'Stale artifact'

    $target.status = 'Timeout'
    $target.killedBy = @()
    Save recovery-report.json $recoveryReport
    Save-Evidence
    $legacy = Measure-Fixture
    if ($legacy.killed -ne 4 -or $legacy.mutants.Where({$_.candidateIdentity -ceq $identity})[0].status -cne 'timed-out') {
        throw 'Legacy policy granted targeted timeout credit'
    }

    $policy = (Get-Content "$root/coverage-policy.yaml" -Raw).
        Replace('implementationVerification:', "implementationVerification:`n  allowNativeTimeoutDetectionCredit: true")
    Set-Content "$root/coverage-policy.yaml" $policy -NoNewline
    $greenEvidence = Read-FixtureJson 'green.json'
    $policyHash = (Get-Inputs @('coverage-policy.yaml'))['coverage-policy.yaml']
    $greenEvidence.inputs['coverage-policy.yaml'] = $policyHash
    Save green.json $greenEvidence
    $plan.inputs['coverage-policy.yaml'] = $policyHash
    $plan.inputs['green.json'] = (Get-Inputs @('green.json'))['green.json']
    Save-Evidence

    $admitted = Measure-Fixture
    $row = $admitted.mutants.Where({$_.candidateIdentity -ceq $identity})[0]
    if ($admitted.killed -ne 5 -or $admitted.policyDenominator -ne 6 -or $admitted.targetedKilled -ne 1 -or
        $row.nativeStatus -cne 'Ignored' -or $row.targetedStatus -cne 'Timeout' -or
        $row.detectionMechanism -cne 'native-timeout' -or $row.acceptanceDisposition -cne 'detected' -or
        $admitted.targetedCampaigns[0].nativeScore -ne $observed.targetedCampaigns[0].nativeScore -or
        $admitted.criticalObligations[0].status -cne 'unresolved') {
        throw 'Targeted timeout must preserve both raw statuses and native score, count once, and withhold named critical attribution'
    }
    $target.statusReason = 'The test host crashed while running the test'
    Save recovery-report.json $recoveryReport
    Save-Evidence
    Require-Rejection { Measure-Fixture } 'infrastructure failure'

    [pscustomobject]@{
        status='passed';nativeScore=$observed.nativeScore;policyScore=$observed.policyScore;policyDenominator=$observed.policyDenominator
        killed=$observed.killed;targetedKilled=$observed.targetedKilled;targetedCampaigns=$observed.targetedCampaigns
        cases=@('real recovery kill','duplicate identity and selection','stale or incompatible evidence',
            'legacy targeted timeout','opt-in targeted timeout','critical attribution withheld','targeted timeout host crash')
    } | ConvertTo-Json -Depth 8
} finally {
    $fullRoot = [IO.Path]::GetFullPath($root)
    if (![string]::Equals((Split-Path -Parent $fullRoot), [IO.Path]::GetTempPath().TrimEnd([IO.Path]::DirectorySeparatorChar), [StringComparison]::OrdinalIgnoreCase) -or
        (Split-Path -Leaf $fullRoot) -notmatch '^native-recovery-[0-9a-f-]{36}$') { throw 'Unexpected fixture cleanup path' }
    Remove-Item -LiteralPath $fullRoot -Recurse -Force
}
