#requires -Version 7.4
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ProjectRoot)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $ProjectRoot).Path
$governance = "$PSScriptRoot/../../../../verification-governance"
. "$governance/scripts/Common.ps1"
$runPath = 'output/execution.json'
$run = Get-Content -LiteralPath (Resolve-Artifact $root $runPath) -Raw | ConvertFrom-Json -AsHashtable
if ($run.producer -cne 'literal-integration-fixture' -or $run.tests.Count -ne 1) {
    throw 'Expected the isolated native Counter literal integration fixture'
}
$candidate = $run.candidate
$testName = $run.tests[0]
$testFile = 'ObligationExamples/Tests.cs'
$projectFile = 'ObligationExamples/ObligationExamples.csproj'
$configurationPath = 'stryker.json'
$snapshotPath = '.verification-snapshot.json'
$prefix = 'output/scorer-fixture'
$fixtureDirectory = Join-Path $root $prefix
if (Test-Path -LiteralPath $fixtureDirectory) { throw 'The scorer fixture output directory already exists' }
$null = New-Item -ItemType Directory -Path $fixtureDirectory

function Save-FixtureRecord([string]$Path,$Value) {
    $Value | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath (Join-Path $root $Path)
}
function Get-FixturePins([string[]]$Paths) {
    $pins = [ordered]@{}
    foreach ($path in $Paths) { $pins[$path] = Get-Hash $root $path }
    return $pins
}
function New-FixtureEvidence($Phase,$Inputs,$Status,$Command,$Log,$ToolVersions,$Gate) {
    @{
        schemaVersion=1; producer='synthetic-native-fixture'; phase=$Phase; inputs=$Inputs
        assumptions=@(); limitations=@('Native score and execution are synthetic. Literal evidence is an actual run.')
        blockers=@(); status=$Status; toolVersions=$ToolVersions
        commands=@(@{command=$Command; exitCode=0; logPath=$Log})
        gates=@(@{id=$Gate; status=$Status; reason='Combined fixture for the scorer integration boundary'})
    }
}
$snapshot = Get-Content -LiteralPath (Resolve-Artifact $root $snapshotPath) -Raw | ConvertFrom-Json -AsHashtable
$versions = @{stryker='5.2.0'; compiler=$run.toolVersions.compiler; runtime=$run.toolVersions.runtime; runner=$run.toolVersions.runner}
$greenPath = "$prefix/green.json"
$planPath = "$prefix/plan.json"
$nativePath = "$prefix/native.json"
$executionPath = "$prefix/native-execution.json"
$reviewPath = "$prefix/review.json"
$logPath = "$prefix/synthetic-native.log"
$frozen = @($snapshot.inputs.Keys) + $snapshotPath
Save-FixtureRecord $greenPath (New-FixtureEvidence 'implementation-test' (Get-FixturePins ($frozen + $run.baseline.logPath)) 'passed' $run.baseline.command $run.baseline.logPath $versions 'GREEN')
$campaign = @{
    id='literal-fixture'; kind='acceptance'; scope=@($candidate.file); productionRoot='Counter'; testProjects=@($projectFile)
    testSources=@($testFile); testBoundary='unit'; configuration=$configurationPath; coverageAnalysis='off'; runner='vstest'
    toolVersion='5.2.0'; parallelism=1; budgetSeconds=120; command='synthetic-stryker'
}
Save-FixtureRecord $planPath @{
    schemaVersion=1; acceptanceScope='LITERAL-FIXTURE'; productionScope=@($candidate.file); riskProfile='critical'
    greenEvidence=$greenPath; greenGateId='GREEN'; inputs=(Get-FixturePins ($frozen + $greenPath)); campaigns=@($campaign)
    criticalObligations=@(@{id='COUNTER-RANGE';file=$candidate.file;mutator=$candidate.mutator;replacement=$candidate.replacement;location=$candidate.location;acceptedKillingTests=@($testName)})
}
$nativeSource = [IO.File]::ReadAllText((Resolve-Artifact $root $candidate.file))
$testSource = [IO.File]::ReadAllText((Resolve-Artifact $root $testFile))
Save-FixtureRecord $nativePath @{
    schemaVersion=2; projectRoot='/synthetic-snapshot/Counter'
    files=@{"/synthetic-snapshot/$($candidate.file)"=@{
        source=$nativeSource; mutants=@(@{id='fixture-ignored';mutatorName=$candidate.mutator;replacement=$candidate.replacement;location=$candidate.location;status='Ignored';killedBy=@()})
    }}
    testFiles=@{"/synthetic-snapshot/$testFile"=@{source=$testSource; tests=@(@{id='fixture-test';name=$testName})}}
}
Set-Content -LiteralPath (Join-Path $root $logPath) @(
    'Version: 5.2.0','[00:00:00 INF] 1 mutants created','[00:00:01 INF] Time Elapsed 00:00:01','[00:00:01 INF] The final mutation score is 0 %'
)
Save-FixtureRecord $executionPath (New-FixtureEvidence 'implementation-mutation' (Get-FixturePins ($frozen + @($greenPath,$planPath,$nativePath,$logPath))) 'pending' $campaign.command $logPath $versions 'MUTATE')

# Use the known assertion and the raw TRX's exact multiline message.
[xml]$trx = Get-Content -LiteralPath (Resolve-Artifact $root $run.mutant.trxPath) -Raw
$message = $trx.TestRun.Results.UnitTestResult.Output.ErrorInfo.Message
if ($message -cnotmatch '^Assert\.False\(\) Failure' -or $message -cnotmatch 'Expected: False' -or $message -cnotmatch 'Actual:\s+True') {
    throw 'The actual failure differs from the expected fixture assertion'
}
Save-FixtureRecord $reviewPath @{
    schemaVersion=2; snapshotPath=$snapshotPath; inputs=(Get-FixturePins @($planPath,$nativePath,$executionPath,$runPath))
    dispositions=@(@{
        id='fixture-ignored'; status='killed'; evidencePath=$runPath; reviewer='fixture-validation-reviewer'
        reason='The zero input changed from rejected to accepted. The same pristine test passed.'
        assertions=@(@{test=$testName;message=$message;file=$testFile;line=13})
    })
}
$measure = "$PSScriptRoot/../scripts/Measure-StrykerMutation.ps1"
$report = & $measure -ProjectRoot $root -PlanPath $planPath -CampaignId $campaign.id -ReportPath $nativePath -ExecutionPath $executionPath -ReviewPath $reviewPath
if ($report.policyScore -ne 100 -or $report.policyDenominator -ne 1 -or $report.supplementalKilled -ne 1 -or
    $report.mutants[0].nativeStatus -cne 'Ignored' -or $report.criticalObligations[0].status -cne 'detected') {
    throw 'Expected a separate supplemental kill, preserved native classification and detected obligation'
}
Save-FixtureRecord "$prefix/unified-result.json" $report
'Actual literal compilation and xUnit assertion evidence passed unified scoring against a synthetic native report'
