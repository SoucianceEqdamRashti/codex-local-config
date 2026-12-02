#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$FixtureRoot,
    [Parameter(Mandatory)][string]$ProjectRoot
)
$ErrorActionPreference = 'Stop'
$governance = "$PSScriptRoot/../../../../verification-governance"
. "$governance/scripts/Common.ps1"
$fixture = (Resolve-Path -LiteralPath $FixtureRoot).Path
$root = (New-Item -ItemType Directory -Path $ProjectRoot -Force).FullName
$summary = Get-Content -LiteralPath "$fixture/evidence-stable/summary.json" -Raw | ConvertFrom-Json -AsHashtable
$nativeSummary = Get-Content -LiteralPath "$fixture/evidence-ignored/summary.json" -Raw | ConvertFrom-Json -AsHashtable
$configuration = 'evidence-ignored/stryker-config.json'
$native = 'evidence-ignored/native/reports/mutation-report.json'
$testFile = 'Probe.Tests/Fixture.cs'
$planPath = 'fixture-plan.json'
$executionPath = 'fixture-native-execution.json'
$literalPath = 'fixture-literal-execution.json'
$reviewPath = 'fixture-review.json'
$snapshotPath = 'fixture-snapshot.json'
$greenPath = 'fixture-green.json'
$mutatedSourcePath = 'evidence-stable/Arithmetic.mutated.cs'

function Save-FixtureRecord([string]$Path, $Value) {
    $Value | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath (Join-Path $root $Path)
}
function Copy-Pinned([string]$Path, [string]$Folder, [string]$Sha256) {
    $source = Resolve-Artifact $Folder $Path
    if ((Get-Hash $Folder $Path) -cne $Sha256) { throw "Stale fixture artifact: $Path" }
    $destination = Join-Path $root $Path
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force
    Copy-Item -LiteralPath $source -Destination $destination -Force
}
function Get-FixturePins([string[]]$Paths) {
    $pins = [ordered]@{}
    foreach ($path in $Paths) { $pins[$path] = Get-Hash $root $path }
    return $pins
}
function New-FixtureEvidence($Phase, $Inputs, $Status, $Commands, $Gate) {
    @{
        schemaVersion=1; producer='mtp-executable-fixture'; phase=$Phase; inputs=$Inputs
        assumptions=@(); limitations=@('A synthetic approval exercises admission for actual isolated fixture outputs.')
        blockers=@(); status=$Status; toolVersions=$versions; commands=$Commands
        gates=@(@{id=$Gate; status=$Status; reason='Isolated MTP interoperability fixture'})
    }
}

$cases = @(
    foreach ($fixtureCase in $summary.cases) {
        $stages = @($fixtureCase.pristine,$fixtureCase.mutant)
        foreach ($stage in $stages) { $null = $stage.Remove('elapsedSeconds') }
        @{
            id=$fixtureCase.uid; test=$fixtureCase.method; testProject=$summary.testProject
            baseline=$stages[0]; mutant=$stages[1]
        }
    }
)
$pristine = $summary.runs['pristine-build']
$compilation = $summary.runs['mutant-build']
$null = $pristine.Remove('elapsedSeconds')
$null = $compilation.Remove('elapsedSeconds')
$pins = @($pristine.logPath,$compilation.logPath,$mutatedSourcePath)
foreach ($case in $cases) { $pins += @($case.baseline.logPath,$case.baseline.trxPath,$case.mutant.logPath,$case.mutant.trxPath) }
foreach ($path in $pins) { Copy-Pinned $path $fixture $summary.outputs[$path] }
$nativeCommand = $nativeSummary.commands.native
foreach ($path in $configuration,$native,$nativeCommand.logPath) { Copy-Pinned $path $fixture $nativeSummary.outputs[$path] }
foreach ($path in $summary.inputs.Keys) { Copy-Pinned $path "$fixture/uid-snapshot" $summary.inputs[$path] }

$versions = @{
    stryker='5.2.0'; compiler='5.0.0-2.26373.116'; runtime='10.0.11'; runner='mtp/xunit.v3/3.2.2'
}
(Get-Content -LiteralPath "$governance/templates/coverage-policy.yaml" -Raw).
    Replace('status: pending', 'status: approved').Replace('approvedBy: null', 'approvedBy: isolated-fixture') |
    Set-Content -LiteralPath (Join-Path $root 'coverage-policy.yaml')
$frozen = @($summary.inputs.Keys) + @('coverage-policy.yaml',$configuration)
Save-FixtureRecord $snapshotPath @{schemaVersion=1;baseRevision=('a'*40);inputs=(Get-FixturePins $frozen)}
$frozen += $snapshotPath
$greenLogs = @($cases | ForEach-Object { $_.baseline.logPath })
$greenCommands = @(
    $cases | ForEach-Object { @{command=$_.baseline.command;exitCode=$_.baseline.exitCode;logPath=$_.baseline.logPath} }
)
Save-FixtureRecord $greenPath (New-FixtureEvidence 'implementation-test' (Get-FixturePins ($frozen + $greenLogs)) 'passed' $greenCommands 'GREEN')
$campaign = @{
    id='mtp-primary';kind='acceptance';configuration=$configuration;command=$nativeCommand.command
    runner='mtp';coverageAnalysis='perTest';parallelism=1;budgetSeconds=120;toolVersion=$versions.stryker
    productionRoot='Target';scope=@($summary.candidate.file)
    testBoundary='unit';testProjects=@($summary.testProject);testSources=@($testFile)
}
Save-FixtureRecord $planPath @{
    schemaVersion=1;acceptanceScope='MTP-FIXTURE';productionScope=$campaign.scope;riskProfile='critical'
    greenEvidence=$greenPath;greenGateId='GREEN';inputs=(Get-FixturePins ($frozen + $greenPath))
    campaigns=@($campaign)
    criticalObligations=@(@{
        id='CHECK-ARITHMETIC';file=$summary.candidate.file;mutator=$summary.candidate.mutator
        replacement=$summary.candidate.replacement;location=$summary.candidate.location
        acceptedKillingTests=@('Probe.Fixture.Rows')
    })
}
$executionPins = Get-FixturePins ($frozen + @($greenPath,$planPath,$native,$nativeCommand.logPath))
Save-FixtureRecord $executionPath (New-FixtureEvidence 'implementation-mutation' $executionPins 'pending' @(
    @{command=$nativeCommand.command;exitCode=$nativeCommand.exitCode;logPath=$nativeCommand.logPath}
) 'MUTATE')
Save-FixtureRecord $literalPath @{
    schemaVersion=2;platform='mtp';producer='mtp-literal-fixture'
    inputs=(Get-FixturePins ($frozen + $pins));candidate=$summary.candidate
    mutatedSourceSha256=(Get-Hash $root $mutatedSourcePath);mutatedSourcePath=$mutatedSourcePath
    toolVersions=@{compiler=$versions.compiler;runtime=$versions.runtime;runner=$versions.runner}
    tests=@('Probe.Fixture.Fact','Probe.Fixture.Rows');testCases=$cases
    pristineCompilation=$pristine;compilation=$compilation
}
$assertions = @(
    foreach ($fixtureCase in $summary.cases | Where-Object { $_.mutantReport.outcome -ceq 'Failed' }) {
        $line = if ($fixtureCase.method -ceq 'Probe.Fixture.Fact') { 10 } else { 18 }
        @{test=$fixtureCase.method;caseId=$fixtureCase.uid;message=$fixtureCase.mutantReport.message;file=$testFile;line=$line}
    }
)
Save-FixtureRecord $reviewPath @{
    schemaVersion=2;snapshotPath=$snapshotPath;inputs=(Get-FixturePins @($planPath,$native,$executionPath,$literalPath))
    dispositions=@(@{
        id=$nativeSummary.candidate.id;status='killed';evidencePath=$literalPath;reviewer='mtp-fixture-assertion-review'
        reason='The fact and positive-input row observe the arithmetic delta. The zero row passes both builds.'
        assertions=$assertions
    })
}
$parameters = @{
    ProjectRoot=$root;PlanPath=$planPath;CampaignId=$campaign.id;ReportPath=$native
    ExecutionPath=$executionPath;ReviewPath=$reviewPath
}
$result = & "$PSScriptRoot/../scripts/Measure-StrykerMutation.ps1" @parameters
$candidate = @($result.mutants | Where-Object id -CEQ $nativeSummary.candidate.id)
if ($result.policyDenominator -ne 6 -or $result.killed -ne 5 -or $result.supplementalKilled -ne 1 -or
    $candidate.Count -ne 1 -or $candidate[0].nativeStatus -cne 'Ignored' -or
    $result.criticalObligations[0].status -cne 'detected' -or $result.status -cne 'failed') {
    throw 'The case-attributed literal kill must be credited once, with the unrelated ignored candidate still in the denominator'
}
Save-FixtureRecord 'fixture-unified-result.json' $result
'RealMtpFactAndTheoryRowsContributeOneReviewedKill passed'

$savedReview = Get-Content -LiteralPath (Resolve-Artifact $root $reviewPath) -Raw
$mismatchedReview = $savedReview | ConvertFrom-Json -AsHashtable
$unchanged = @($summary.cases | Where-Object { $_.mutantReport.outcome -ceq 'Passed' })
if ($unchanged.Count -ne 1) { throw 'Expected exactly one unchanged theory row' }
$mismatchedReview.dispositions[0].assertions[1].caseId = $unchanged[0].uid
try {
    Save-FixtureRecord $reviewPath $mismatchedReview
    try {
        & "$PSScriptRoot/../scripts/Measure-StrykerMutation.ps1" @parameters | Out-Null
        throw 'Accepted a review that attributed a real assertion to an unchanged row'
    } catch {
        if ($_.Exception.Message -cnotlike '*attributable assertion review*') { throw }
    }
} finally {
    [IO.File]::WriteAllText((Join-Path $root $reviewPath), $savedReview)
}
'ReviewCannotAttributeRealTheoryFailureToPassingRow passed'
