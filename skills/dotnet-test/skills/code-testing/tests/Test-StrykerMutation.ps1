#Requires -Version 7.4
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) "mutation-evidence-$([guid]::NewGuid())"
$null = New-Item -ItemType Directory -Path "$root/src"
$governance = "$PSScriptRoot/../../../../verification-governance"
$measure = "$PSScriptRoot/../scripts/Measure-StrykerMutation.ps1"

function Save([string]$Path, $Value) {
    $Value | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath "$root/$Path"
}
function Get-Inputs([string[]]$Paths) {
    $inputs = @{}
    foreach ($path in $Paths) { $inputs[$path] = (Get-FileHash "$root/$path").Hash.ToLowerInvariant() }
    $inputs
}
function Require-Rejection([scriptblock]$Action, [string]$Fragment) {
    try { & $Action | Out-Null } catch {
        if ($_.Exception.Message -like "*$Fragment*") { return }
        throw
    }
    throw "Accepted malformed evidence expected to fail with $Fragment"
}

try {
    (Get-Content "$governance/templates/coverage-policy.yaml" -Raw).
        Replace('status: pending', 'status: approved').Replace('approvedBy: null', 'approvedBy: synthetic-fixture') |
        Set-Content "$root/coverage-policy.yaml"
    Set-Content "$root/src/Counter.cs" 'public sealed class Counter { }'
    Set-Content "$root/Tests.csproj" '<Project />'
    Set-Content "$root/Test.cs" 'A test source fixture'
    Set-Content "$root/green.log" 'Fixture test executed successfully'
    Set-Content "$root/vstest.json" '{"stryker-config":{"test-runner":"vstest","coverage-analysis":"off","concurrency":1}}'

    $records = {
        param($phase, $inputs, $status, $tool, $version, $command, $log, $gate)
        @{
            schemaVersion = 1; producer = 'fixture'; phase = $phase; inputs = $inputs
            assumptions = @(); limitations = @(); blockers = @(); status = $status
            toolVersions = @{ $tool = $version }
            commands = @(@{ command = $command; exitCode = 0; logPath = $log })
            gates = @(@{ id = $gate; status = $status; reason = 'Synthetic test evidence' })
        }
    }
    $greenInputs = Get-Inputs @('coverage-policy.yaml','src/Counter.cs','Tests.csproj','Test.cs','green.log')
    Save green.json (& $records 'implementation-test' $greenInputs 'passed' 'dotnet' '10.0.100' 'dotnet test' 'green.log' 'REQUIRED-TESTS')
    $campaign = @{
        id = 'required'; kind = 'acceptance'; scope = @('src/Counter.cs'); testProjects = @('Tests.csproj'); testSources = @('Test.cs')
        productionRoot = 'src'; testBoundary = 'unit'; configuration = 'vstest.json'; coverageAnalysis = 'off'; runner = 'vstest'
        toolVersion = '5.2.0'; parallelism = 1; budgetSeconds = 120; command = 'dotnet stryker --config-file vstest.json'
    }
    $location = @{ start = @{ line=1; column=1 }; end = @{ line=1; column=5 } }
    $plan = @{
        schemaVersion = 1; acceptanceScope = 'FEATURE-A'; productionScope = @('src/Counter.cs'); riskProfile='critical'
        inputs = Get-Inputs @('coverage-policy.yaml','src/Counter.cs','Tests.csproj','Test.cs','green.json','vstest.json')
        greenEvidence = 'green.json'; greenGateId = 'REQUIRED-TESTS'
        criticalObligations = @(@{id='CAS';file='src/Counter.cs';mutator='condition negation';replacement='false';location=$location;acceptedKillingTests=@('CounterTests.RejectsStaleWrite')})
        campaigns = @($campaign)
    }
    Save plan.json $plan

    $report = @{
        schemaVersion=2; projectRoot='/snapshot/src'; thresholds=@{high=80;low=60}
        files = @{
            '/snapshot/src/Counter.cs' = @{
                source = Get-Content "$root/src/Counter.cs" -Raw
                mutants = @(
                    @{ id='0'; mutatorName='condition negation'; replacement='false'; location=$location; status='Killed'; killedBy=@('a') },
                    @{ id='1'; mutatorName='decrement'; replacement='--'; location=$location; status='Timeout'; killedBy=@() },
                    @{ id='2'; mutatorName='remove'; replacement=''; location=$location; status='CompileError'; killedBy=@() },
                    @{ id='3'; mutatorName='replace'; replacement='y'; location=$location; status='Ignored'; killedBy=@() }
                )
            }
        }
        testFiles = @{ '/snapshot/Test.cs' = @{source=(Get-Content "$root/Test.cs" -Raw); tests=@(@{id='a';name='CounterTests.RejectsStaleWrite'})} }
    }
    function Save-Campaign([int]$Generated = 4) {
        Save report.json $report
        Set-Content "$root/stryker.log" @('Version: 5.2.0',"[00:00:00 INF] $Generated mutants created",'[00:00:01 INF] Time Elapsed 00:00:01.1000000','[00:00:01 INF] The final mutation score is 100.00 %')
        $inputs = Get-Inputs (@($plan.inputs.Keys) + @('plan.json','report.json','stryker.log'))
        Save execution.json (& $records 'implementation-mutation' $inputs 'pending' 'stryker' '5.2.0' $campaign.command 'stryker.log' 'IMPLEMENTATION-MUTATION')
    }
    function Measure-Fixture {
        & $measure -ProjectRoot $root -PlanPath plan.json -CampaignId $campaign.id -ReportPath report.json -ExecutionPath execution.json
    }
    Save-Campaign
    $aggregate = "$PSScriptRoot/../scripts/Measure-MutationCampaigns.ps1"
    if ((& $aggregate -ProjectRoot $root -PlanPath plan.json -CampaignEvidence @{}).status -ne 'pending') {
        throw 'Missing required campaign must remain pending'
    }
    $binding = @{ required=@{reportPath='report.json';executionPath='execution.json'} }
    if ((& $aggregate -ProjectRoot $root -PlanPath plan.json -CampaignEvidence $binding).status -ne 'failed') {
        throw 'Failed mandatory campaign must fail the acceptance scope'
    }
    $result = Measure-Fixture
    if ($result.nativeScore -ne 100 -or $result.policyScore -ne 25 -or $result.policyDenominator -ne 4 -or $result.status -cne 'failed') {
        throw 'Expected independent conservative accounting and failed threshold'
    }
    if ($result.criticalObligations[0].status -cne 'detected') { throw 'Critical kill was lost' }
    $report.files['/snapshot/src/Counter.cs'].mutants[0].killedBy = @()
    Save-Campaign
    if ((Measure-Fixture).criticalObligations[0].status -cne 'unresolved') { throw 'Unattributed critical kill gained acceptance' }
    $report.files['/snapshot/src/Counter.cs'].mutants = @($report.files['/snapshot/src/Counter.cs'].mutants[0])
    Save-Campaign
    Require-Rejection { Measure-Fixture } 'candidate count'
    $campaign.kind = 'pilot'
    Save plan.json $plan
    Save-Campaign
    Require-Rejection { Measure-Fixture } 'exactly one acceptance campaign'
    $campaign.kind = 'acceptance'
    Save plan.json $plan
    Add-Content "$root/Test.cs" 'Changed source'
    Require-Rejection { Measure-Fixture } 'Stale artifact'
    Set-Content "$root/Test.cs" 'A test source fixture'

    $timeout = $report.files['/snapshot/src/Counter.cs'].mutants[0]
    $timeout.status = 'Timeout'
    $timeout.coveredBy = @('a')
    foreach ($enable in @('false','true')) {
        $policy = (Get-Content "$governance/templates/coverage-policy.yaml" -Raw).
            Replace('status: pending', 'status: approved').Replace('approvedBy: null', 'approvedBy: synthetic-fixture').
            Replace('implementationVerification:', "implementationVerification:`n  allowNativeTimeoutDetectionCredit: $enable")
        Set-Content "$root/coverage-policy.yaml" $policy
        $greenInputs = Get-Inputs @('coverage-policy.yaml','src/Counter.cs','Tests.csproj','Test.cs','green.log')
        Save green.json (& $records 'implementation-test' $greenInputs 'passed' 'dotnet' '10.0.100' 'dotnet test' 'green.log' 'REQUIRED-TESTS')
        $plan.inputs = Get-Inputs @('coverage-policy.yaml','src/Counter.cs','Tests.csproj','Test.cs','green.json','vstest.json')
        Save plan.json $plan
        Save-Campaign 1
        $result = Measure-Fixture
        $row = $result.mutants[0]
        if ($row.nativeStatus -cne 'Timeout' -or $result.nativeScore -ne 100 -or
            $result.policyDenominator -ne 1 -or $result.criticalObligations[0].status -cne 'unresolved') {
            throw 'Timeout must preserve native reporting without treating coverage as a named detecting test'
        }
        if ($enable -eq 'true') {
            if ($result.killed -ne 1 -or $row.detectionMechanism -cne 'native-timeout' -or $row.acceptanceDisposition -cne 'detected') {
                throw 'Expected admitted native timeout without supplemental evidence'
            }
        } elseif ($result.killed -ne 0 -or $row.status -cne 'timed-out' -or !$row.creditWithheldReason) {
            throw 'Explicit false must preserve legacy timeout accounting and explain withheld credit'
        }
    }

    $plan.riskProfile = 'medium'
    $plan.criticalObligations = @()
    Save plan.json $plan
    Save-Campaign 1
    $admitted = Measure-Fixture
    if ($admitted.status -cne 'measured' -or $admitted.policyScore -ne 100 -or $admitted.killed -ne 1) {
        throw 'A valid noncritical native timeout must contribute to project acceptance'
    }

    $timeout.killedBy = @('a')
    Save-Campaign 1
    Require-Rejection { Measure-Fixture } 'Invalid native timeout test attribution'
    $timeout.killedBy = @()
    $timeout.statusReason = 'The test host crashed while running the test'
    Save-Campaign 1
    $invalid = Measure-Fixture
    if ($invalid.status -cne 'blocked' -or $invalid.killed -ne 0 -or
        $invalid.mutants[0].acceptanceDisposition -cne 'blocked' -or $invalid.mutants[0].nativeStatus -cne 'Timeout') {
        throw 'A concrete host crash must block native timeout credit while retaining the raw outcome'
    }
    $timeout.Remove('statusReason')
    Save-Campaign 1
    $bound = Get-Content "$root/execution.json" -Raw | ConvertFrom-Json -AsHashtable
    $bound.blockers = @('Confirmed fixture infrastructure failure')
    Save execution.json $bound
    $blocked = Measure-Fixture
    if ($blocked.status -cne 'blocked' -or $blocked.killed -ne 0 -or !$blocked.mutants[0].creditWithheldReason) {
        throw 'Structured execution blockers must prevent native timeout admission'
    }
    $bound.commands[0].exitCode = 1
    Save execution.json $bound
    if ((Measure-Fixture).status -cne 'blocked') { throw 'A failed native execution must block credit' }
    Write-Output 'Passed primary timeout opt-in, legacy false and absent, critical attribution, host crash, failed execution, completeness and stale-input checks'
} finally {
    $fullRoot = [IO.Path]::GetFullPath($root)
    if (![string]::Equals((Split-Path -Parent $fullRoot), [IO.Path]::GetTempPath().TrimEnd([IO.Path]::DirectorySeparatorChar), [StringComparison]::OrdinalIgnoreCase) -or
        (Split-Path -Leaf $fullRoot) -notmatch '^mutation-evidence-[0-9a-f-]{36}$') { throw 'Unexpected fixture cleanup path' }
    Remove-Item -LiteralPath $fullRoot -Recurse -Force
}
