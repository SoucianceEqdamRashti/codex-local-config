#requires -Version 7.4
param([string]$FixtureRoot)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/../../../../verification-governance/scripts/Common.ps1"
. "$PSScriptRoot/../scripts/SupplementalMutationEvidence.ps1"

$ProjectRoot = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) "mtp-mutation-evidence-$([guid]::NewGuid())")).FullName
$test = 'Probe.Fixture.Rows'
$caseId = 'a' * 64
$version = '3.2.2'
$project = 'Fixture.csproj'
$campaign = @{testProjects=@($project); configuration='stryker.json'}
$configuration = @{ 'stryker-config'=@{configuration='Release'} }
function Read-LocalJson($Path,$Schema) { $configuration }
function Must-Reject([scriptblock]$Action,[string]$Expected) {
    try { & $Action | Out-Null } catch {
        if ($_.Exception.Message -like "*$Expected*") { return }
        throw
    }
    throw "Accepted malformed MTP evidence expected to fail with $Expected"
}
function Write-Result($Path,$Outcome='Passed',$ReportTest=$test,$RunId=[guid]::NewGuid(),$ExitCode=0,$TrxTransform={param($xml) $xml}) {
    $methodParts = $ReportTest.Split('.')
    $class = $methodParts[0..($methodParts.Count-2)] -join '.'
    $method = $methodParts[-1]
    $testRunId = [guid]::NewGuid()
    $failed = [int]($Outcome -ceq 'Failed')
    $passed = [int]($Outcome -ceq 'Passed')
    $output = if ($failed) { '<Output><ErrorInfo><Message>Assert.Equal() Failure</Message><StackTrace>  at Probe.Fixture.Rows(Int32 input) in /snapshot/Tests.cs:line 13</StackTrace></ErrorInfo></Output>' } else { '' }
    $trx = @"
<TestRun id="$RunId" xmlns="http://microsoft.com/schemas/VisualStudio/TeamTest/2010">
  <Results><UnitTestResult testName="Selected row" testId="$testRunId" executionId="$testRunId" outcome="$Outcome">$output</UnitTestResult></Results>
  <TestDefinitions><UnitTest id="$testRunId" name="Selected row" storage="/snapshot/bin/Release/net10.0/Fixture.dll"><Execution id="$testRunId" /><TestMethod className="$class" name="$method" codeBase="/snapshot/bin/Release/net10.0/Fixture.dll" adapterTypeName="executor://$RunId/xunit.v3/$version" /></UnitTest></TestDefinitions>
  <TestEntries><TestEntry testId="$testRunId" executionId="$testRunId" /></TestEntries>
  <ResultSummary outcome="$Outcome"><Counters total="1" executed="1" passed="$passed" failed="$failed" error="0" aborted="0" timeout="0" inconclusive="0" notRunnable="0" notExecuted="0" disconnected="0" inProgress="0" pending="0" /></ResultSummary>
</TestRun>
"@
    & $TrxTransform $trx | Set-Content -LiteralPath "$ProjectRoot/$Path.trx"
    @"
xUnit.net v3 Microsoft.Testing.Platform v1 Runner v$version+728c1dce01 (64-bit .NET 10.0.15)
    - /snapshot/.literal-mutation-results/literal.trx
Test run summary: ${Outcome}! - /snapshot/bin/Release/net10.0/Fixture.dll (net10.0|x64)
  total: 1
  failed: $failed
  succeeded: $passed
  skipped: 0
"@ | Set-Content -LiteralPath "$ProjectRoot/$Path.log"
    return @{
        trxPath="$Path.trx";logPath="$Path.log";exitCode=$ExitCode;timedOut=$false
        command=(ConvertTo-Json -Compress @('dotnet','run','--project',$project,'--configuration','Release','--no-build','--no-restore','--','--filter-uid',$caseId,'--pre-enumerate-theories','on','--report-xunit-trx','--report-xunit-trx-filename','literal.trx','--results-directory','.literal-mutation-results'))
    }
}
try {
    $run = Write-Result pristine
    $case = @{id=$caseId;test=$test;testProject=$project}
    $passed = Read-MtpMutationCase $run $case $campaign 'pristine' "mtp/xunit.v3/$version"
    if ($passed.outcome -cne 'Passed') { throw 'Expected completed selected pristine row' }
    $failed = Read-MtpMutationCase (Write-Result mutant Failed -ExitCode 2) $case $campaign 'mutant' "mtp/xunit.v3/$version"
    if ($failed.outcome -cne 'Failed' -or $failed.message -cne 'Assert.Equal() Failure') { throw 'Expected completed attributable selected row' }
    $wrongUid = $run.Clone()
    $wrongUid.command = $wrongUid.command.Replace($caseId, ('b' * 64))
    Must-Reject { Read-MtpMutationCase $wrongUid $case $campaign 'pristine' "mtp/xunit.v3/$version" } 'MTP selected test command'
    $extraArgument = $run.Clone()
    $extraArgument.command = $extraArgument.command.Replace(',"--pre-enumerate-theories"', ',"--filter-uid","extra","--pre-enumerate-theories"')
    Must-Reject { Read-MtpMutationCase $extraArgument $case $campaign 'pristine' "mtp/xunit.v3/$version" } 'MTP selected test command'
    Must-Reject { Read-MtpMutationCase (Write-Result wrongMethod -ReportTest 'Probe.Fixture.Other') $case $campaign 'pristine' "mtp/xunit.v3/$version" } 'unexpected'
    Must-Reject { Read-MtpMutationCase (Write-Result infrastructure Failed -ExitCode 1) $case $campaign 'mutant' "mtp/xunit.v3/$version" } 'exit code'
    Must-Reject { Read-MtpMutationCase (Write-Result incomplete Passed -TrxTransform {param($xml) $xml.Replace('total="1"','total="2"')}) $case $campaign 'pristine' "mtp/xunit.v3/$version" } 'Incomplete'
    Must-Reject { Read-MtpMutationCase (Write-Result duplicate Passed -TrxTransform { param($xml) $xml -creplace '(<UnitTestResult [^>]+>.*?</UnitTestResult>)', '$1$1' }) $case $campaign 'pristine' "mtp/xunit.v3/$version" } 'Duplicate'
    Must-Reject { Read-MtpMutationCase (Write-Result badEntry Passed -TrxTransform {param($xml) $xml -creplace '(<TestEntry testId=")[^"]+', '${1}other' }) $case $campaign 'pristine' "mtp/xunit.v3/$version" } 'identity'
    Must-Reject { Read-MtpMutationCase (Write-Result aborted Passed -TrxTransform {param($xml) $xml.Replace('error="0"','error="0" passedButRunAborted="1"')}) $case $campaign 'pristine' "mtp/xunit.v3/$version" } 'passedButRunAborted'
    Must-Reject { Read-MtpMutationCase (Write-Result unexpectedAssembly Passed -TrxTransform {param($xml) $xml.Replace('Fixture.dll','Other.dll')}) $case $campaign 'pristine' "mtp/xunit.v3/$version" } 'selected project output'
    Must-Reject { Read-MtpMutationCase $run $case $campaign 'pristine' 'mtp/xunit.v3/3.2.1' } 'reporter'
    'MTP selected UID evidence and incomplete, duplicate, incompatible and infrastructure negatives passed'
} finally {
    Remove-Item -LiteralPath $ProjectRoot -Recurse -Force
}

if ($FixtureRoot) {
    $ProjectRoot = (Resolve-Path -LiteralPath $FixtureRoot).Path
    $project = 'Probe.Tests/Probe.Tests.csproj'
    $campaign.testProjects = @($project)
    $summary = Get-Content -LiteralPath "$ProjectRoot/evidence-stable/summary.json" -Raw | ConvertFrom-Json -AsHashtable
    $native = Get-Content -LiteralPath "$ProjectRoot/evidence-stable/native/reports/mutation-report.json" -Raw | ConvertFrom-Json -AsHashtable
    $namesById = @{}
    foreach ($testFile in $native.testFiles.Values) {
        foreach ($nativeCase in $testFile.tests) { $namesById[$nativeCase.id] = $nativeCase.name }
    }
    $record = @{
        tests=@('Probe.Fixture.Fact','Probe.Fixture.Rows'); toolVersions=@{runner="mtp/xunit.v3/$version"}
        testCases=@(foreach ($fixtureCase in $summary.cases) {
            @{id=$fixtureCase.uid;test=$fixtureCase.method;testProject=$project;baseline=$fixtureCase.pristine;mutant=$fixtureCase.mutant}
        })
    }
    $completed = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $pristine = Read-MtpMutationCases $record $campaign $namesById 'baseline' $completed
    $mutant = Read-MtpMutationCases $record $campaign $namesById 'mutant' $completed
    Assert-MtpMutationCompilation $summary.runs['pristine-build'] $pristine $project $campaign 'pristine'
    Assert-MtpMutationCompilation $summary.runs['mutant-build'] $mutant $project $campaign 'mutant'
    $differentBuild = $summary.runs['mutant-build'].Clone()
    $differentBuild.command = $differentBuild.command.TrimEnd(']') + ',"--no-dependencies"]'
    Must-Reject { Assert-MtpMutationCompilation $differentBuild $mutant $project $campaign 'mutant' } 'build configuration option'
    if ($completed.Count -ne 6 -or @($pristine.Values | Where-Object outcome -CEQ 'Passed').Count -ne 3 -or
        @($mutant.Values | Where-Object outcome -CEQ 'Passed').Count -ne 1 -or
        @($mutant.Values | Where-Object outcome -CEQ 'Failed').Count -ne 2) {
        throw 'Expected an unchanged passing theory row, a failing theory row and a failing fact'
    }
    foreach ($fixtureCase in $summary.cases) {
        $actual = $mutant[$fixtureCase.uid]
        if ($actual.outcome -cne $fixtureCase.mutantReport.outcome -or $actual.message -cne ($fixtureCase.mutantReport.message ?? '') -or
            ($actual.outcome -ceq 'Failed' -and $actual.message -cnotmatch '^Assert\.Equal\(\) Failure')) {
            throw "Unexpected real xUnit assertion attribution: $($fixtureCase.uid)"
        }
    }
    Must-Reject { Read-MtpMutationCases $record $campaign $namesById 'baseline' $completed } 'Duplicate MTP runner report identity'
    $record.testCases = @($record.testCases | Select-Object -First 2)
    $fresh = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    Must-Reject { Read-MtpMutationCases $record $campaign $namesById 'baseline' $fresh } 'Incomplete baseline MTP case selection against native discovery'
    'Actual xUnit v3 MTP fact and theory evidence validated with six native invocations and the exact failing theory row'
}
