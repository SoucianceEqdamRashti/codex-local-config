#requires -Version 7.4
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ProjectRoot)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $ProjectRoot).Path
$scripts = "$PSScriptRoot/../scripts"
. "$scripts/../../../../verification-governance/scripts/Common.ps1"
. "$scripts/SupplementalMutationEvidence.ps1"

$prefix = 'output/mixed'
$snapshotPath = "$prefix/snapshot.json"
$environmentPath = "$prefix/environment.json"
$recoveryConfigPath = "$prefix/recovery-config.json"
$planPath = "$prefix/plan.json"
$greenPath = "$prefix/green.json"
$reviewPath = "$prefix/review.json"
$literalPath = "$prefix/literal-execution.json"
$testFile = 'ObligationExamples/Tests.cs'
$testProject = 'ObligationExamples/ObligationExamples.csproj'
$run = Get-Content -LiteralPath (Resolve-Artifact $root 'output/execution.json') -Raw | ConvertFrom-Json -AsHashtable
if ($run.producer -cne 'literal-integration-fixture' -or $run.tests.Count -ne 1) {
    throw 'Expected a completed isolated VSTest Counter run'
}
$null = New-Item -ItemType Directory -Force -Path (Join-Path $root $prefix)
$testName = $run.tests[0]

function Save-FixtureRecord([string]$Path, $Value) {
    $Value | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath (Join-Path $root $Path)
}
function Get-FixturePins([string[]]$Paths) {
    $pins = [ordered]@{}
    foreach ($path in $Paths) { $pins[$path] = Get-Hash $root $path }
    return $pins
}
function New-FixtureEvidence($Phase, $Inputs, $Status, $Command, $Log, $Gate) {
    @{
        schemaVersion=1; producer='synthetic-native-fixture'; phase=$Phase; inputs=$Inputs
        assumptions=@(); limitations=@('Native primary and recovery records are synthetic. Literal VSTest logs and TRX came from actual executions.')
        blockers=@(); status=$Status; toolVersions=$versions
        commands=@(@{command=$Command; exitCode=0; logPath=$Log})
        gates=@(@{id=$Gate; status=$Status; reason='Mixed evidence regression fixture'})
    }
}
function New-NativeRow([string]$Id, $Candidate, [string]$Status) {
    @{
        id=$Id; mutatorName=$Candidate.mutator; replacement=$Candidate.replacement
        location=$Candidate.location; status=$Status
        killedBy=if ($Status -ceq 'Killed') { @('fixture-test') } else { @() }
        coveredBy=@('fixture-test')
    }
}
function Save-NativePair([string]$Id, $Campaign, $Rows, $Dependencies) {
    $reportPath = "$prefix/$Id.json"
    $executionPath = "$prefix/$Id-execution.json"
    $logPath = "$prefix/$Id.log"
    Save-FixtureRecord $reportPath @{
        schemaVersion=2; projectRoot="/synthetic-$Id/Counter"
        files=@{"/synthetic-$Id/$sourcePath"=@{source=$nativeSource;mutants=$Rows}}
        testFiles=@{"/synthetic-$Id/$testFile"=@{source=$testSource; tests=@(@{id='fixture-test';name=$testName})}}
    }
    Set-Content -LiteralPath (Join-Path $root $logPath) @(
        'Version: 5.2.0', "[00:00:00 INF] $($Rows.Count) mutants created",
        '[00:00:01 INF] Time Elapsed 00:00:01', '[00:00:01 INF] The final mutation score is 100 %'
    )
    Save-FixtureRecord $executionPath (New-FixtureEvidence 'implementation-mutation' (Get-FixturePins (
        @($plan.inputs.Keys) + @($planPath,$reportPath,$logPath) + $Dependencies
    )) 'pending' $Campaign.command $logPath 'MUTATE')
    @{reportPath=$reportPath;executionPath=$executionPath}
}

$versions = @{
    stryker='5.2.0'; sdk=(dotnet --version); compiler=$run.toolVersions.compiler
    runtime=$run.toolVersions.runtime; runner=$run.toolVersions.runner
}
$sourcePath = $run.candidate.file
$nativeSource = [IO.File]::ReadAllText((Resolve-Artifact $root $sourcePath))
$testSource = [IO.File]::ReadAllText((Resolve-Artifact $root $testFile))
$nativeReplacement = @{
    file=$sourcePath; location=@{start=@{line=1;column=1};end=@{line=1;column=2}}
    mutator='fixture mutation'; replacement='X'
}
$recoverable = @{
    file=$sourcePath; location=@{start=@{line=1;column=2};end=@{line=1;column=3}}
    mutator='fixture mutation'; replacement='Y'
}
$identity = Get-NativeCandidate $recoverable (Get-Hash $root $sourcePath) $nativeSource
$recoveryIdentity = Get-TextDigest (ConvertTo-Json -InputObject $identity -Depth 8 -Compress)

Save-FixtureRecord $environmentPath @{
    schemaVersion=1; platform='windows-x64'; dependencyInputs=(Get-FixturePins @($testProject,'Counter/Counter.csproj'))
}
$config = Get-Content -LiteralPath (Resolve-Artifact $root 'stryker.json') -Raw | ConvertFrom-Json -AsHashtable
$config['stryker-config'].mutate = @('**/Counter.cs{1..2}')
Save-FixtureRecord $recoveryConfigPath $config

$previousSnapshot = Get-Content -LiteralPath (Resolve-Artifact $root '.verification-snapshot.json') -Raw | ConvertFrom-Json -AsHashtable
$frozen = @($previousSnapshot.inputs.Keys) + @($recoveryConfigPath,$environmentPath)
Save-FixtureRecord $snapshotPath @{schemaVersion=1; baseRevision=$previousSnapshot.baseRevision; inputs=(Get-FixturePins $frozen)}
$frozen += $snapshotPath
Save-FixtureRecord $greenPath (New-FixtureEvidence 'implementation-test' (Get-FixturePins (
    @($frozen | Where-Object { $_ -cne $recoveryConfigPath }) + @($run.baseline.logPath)
)) 'passed' $run.baseline.command $run.baseline.logPath 'GREEN')

$primary = @{
    id='mixed-primary'; kind='acceptance'; scope=@($sourcePath); productionRoot='Counter'; testProjects=@($testProject)
    testSources=@($testFile); testBoundary='unit'; configuration='stryker.json'; coverageAnalysis='off'; runner='vstest'
    toolVersion='5.2.0'; parallelism=1; budgetSeconds=120
    command='dotnet stryker --config-file stryker.json --break-on-initial-test-failure'
}
$recovery = $primary.Clone()
$recovery.id = 'mixed-recovery'
$recovery.kind = 'recovery'
$recovery.configuration = $recoveryConfigPath
$recovery.command = "dotnet stryker --config-file $recoveryConfigPath --break-on-initial-test-failure"
$recovery.candidateIdentities = @($recoveryIdentity)

$plan = @{
    schemaVersion=1; acceptanceScope='MIXED-FIXTURE'; productionScope=@($sourcePath); riskProfile='critical'
    greenEvidence=$greenPath; greenGateId='GREEN'; inputs=(Get-FixturePins ($frozen + $greenPath))
    recoveryEnvironment=$environmentPath; campaigns=@($primary,$recovery)
    criticalObligations=@(
        foreach ($candidate in @($recoverable,$run.candidate)) {
            @{
                id="COUNTER-$($candidate.location.start.line)-$($candidate.location.start.column)"
                file=$sourcePath; mutator=$candidate.mutator; replacement=$candidate.replacement; location=$candidate.location
                acceptedKillingTests=@($testName)
            }
        }
    )
}
Save-FixtureRecord $planPath $plan

$primaryEntry = Save-NativePair $primary.id $primary @(
    (New-NativeRow 'primary-killed' $nativeReplacement 'Killed')
    (New-NativeRow 'primary-recoverable' $recoverable 'Ignored')
    (New-NativeRow 'primary-literal' $run.candidate 'Ignored')
) @()
$recoveryEntry = Save-NativePair $recovery.id $recovery @(
    (New-NativeRow 'targeted-only-id' $recoverable 'Killed')
) @($primaryEntry.reportPath,$primaryEntry.executionPath)

# Keep the raw VSTest outputs. Re-pin their wrapper to the synthetic mixed plan.
foreach ($path in $frozen) { $run.inputs[$path] = Get-Hash $root $path }
Save-FixtureRecord $literalPath $run
[xml]$trx = Get-Content -LiteralPath (Resolve-Artifact $root $run.mutant.trxPath) -Raw
$message = $trx.TestRun.Results.UnitTestResult.Output.ErrorInfo.Message
if ($message -cnotmatch '^Assert\.False\(\) Failure' -or $message -cnotmatch 'Actual:\s+True') {
    throw 'Expected the isolated zero-input regression assertion'
}
Save-FixtureRecord $reviewPath @{
    schemaVersion=2; snapshotPath=$snapshotPath
    inputs=(Get-FixturePins @($planPath,$primaryEntry.reportPath,$primaryEntry.executionPath,$literalPath))
    dispositions=@(@{
        id='primary-literal'; status='killed'; evidencePath=$literalPath; reviewer='fixture-validation-reviewer'
        reason='The zero input changed from rejected to accepted. The same pristine test passed.'
        assertions=@(@{test=$testName;message=$message;file=$testFile;line=13})
    })
}
$primaryEntry.reviewPath = $reviewPath
$parameters = @{
    ProjectRoot=$root; PlanPath=$planPath
    CampaignEvidence=@{$primary.id=$primaryEntry; $recovery.id=$recoveryEntry}
}
$measure = & "$scripts/Measure-MutationCampaigns.ps1" @parameters
$result = $measure.campaigns[0]
if ($measure.status -cne 'passed' -or $measure.campaigns.Count -ne 1 -or $result.policyScore -ne 100 -or
    $result.policyDenominator -ne 3 -or $result.killed -ne 3 -or $result.supplementalKilled -ne 1 -or
    $result.nativeCandidateCounts.Killed -ne 1 -or $result.nativeCandidateCounts.Ignored -ne 2 -or
    @($result.criticalObligations | Where-Object status -CNE 'detected').Count) {
    throw 'Mixed evidence must preserve the three primary candidates and credit each detection once'
}
Save-FixtureRecord "$prefix/unified-result.json" $measure
'MixedEvidenceCountsPrimaryNativeRecoveryAndActualVSTestLiteralOnce passed'
