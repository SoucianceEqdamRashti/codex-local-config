#requires -Version 7.4
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) "supplemental-evidence-$([guid]::NewGuid())"
$null = New-Item -ItemType Directory -Path "$root/src"
$governance = "$PSScriptRoot/../../../../verification-governance"
$measure = "$PSScriptRoot/../scripts/Measure-StrykerMutation.ps1"
$aggregate = "$PSScriptRoot/../scripts/Measure-MutationCampaigns.ps1"

function Save($Path,$Value) { $Value | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath "$root/$Path" }
function Get-Pins($Paths) {
    $pins = [ordered]@{}
    foreach ($path in $Paths) { $pins[$path] = (Get-FileHash -LiteralPath "$root/$path").Hash.ToLowerInvariant() }
    return $pins
}
function Require-Rejection([scriptblock]$Action,[string]$Fragment) {
    try { & $Action | Out-Null } catch {
        if ($_.Exception.Message -like "*$Fragment*") { return }
        throw
    }
    throw "Accepted malformed evidence expected to fail with $Fragment"
}
function Write-Trx($Path,$Outcome,$Message='') {
    @"
<TestRun xmlns="http://microsoft.com/schemas/VisualStudio/TeamTest/2010">
  <Results><UnitTestResult testId="fixture" outcome="$Outcome"><Output><ErrorInfo><Message>$Message</Message><StackTrace>   at CounterTests.RejectsWrongValue() in /snapshot/Test.cs:line 1</StackTrace></ErrorInfo></Output></UnitTestResult></Results>
  <TestDefinitions><UnitTest id="fixture"><TestMethod className="CounterTests" name="RejectsWrongValue" adapterTypeName="executor://xunit/VsTestRunner3/netcore/" /></UnitTest></TestDefinitions>
  <ResultSummary outcome="$Outcome"><Counters total="1" executed="1" passed="$(if ($Outcome -eq 'Passed') { 1 } else { 0 })" failed="$(if ($Outcome -eq 'Failed') { 1 } else { 0 })" error="0" aborted="0" timeout="0" /></ResultSummary>
</TestRun>
"@ | Set-Content "$root/$Path"
}
function New-VerificationRecord($Phase,$Inputs,$Status,$Command,$Log,$ToolVersions,$Gate) {
    @{
        schemaVersion=1; producer='fixture'; phase=$Phase; inputs=$Inputs; assumptions=@(); limitations=@(); blockers=@()
        status=$Status; toolVersions=$ToolVersions; commands=@(@{command=$Command; exitCode=0; logPath=$Log})
        gates=@(@{id=$Gate; status=$Status; reason='Synthetic integration fixture'})
    }
}
function Save-Native {
    Save native.json $report
    Set-Content "$root/stryker.log" @('Version: 5.2.0',"[00:00:00 INF] $($report.files['/snapshot/src/Counter.cs'].mutants.Count) mutants created",'[00:00:01 INF] Time Elapsed 00:00:01','[00:00:01 INF] The final mutation score is 98.82 %')
    Save execution.json (New-VerificationRecord 'implementation-mutation' (Get-Pins (@($plan.inputs.Keys)+@('plan.json','native.json','stryker.log'))) 'pending' $campaign.command 'stryker.log' $versions 'MUTATE')
}
function Save-Review($Dispositions=$dispositions) {
    $review.dispositions = @($Dispositions)
    $review.inputs = Get-Pins (@('plan.json','native.json','execution.json')+@($review.dispositions | ForEach-Object evidencePath)+@('equivalence.md'))
    Save review.json $review
}
function Invoke-Measure {
    & $measure -ProjectRoot $root -PlanPath plan.json -CampaignId main -ReportPath native.json -ExecutionPath execution.json -ReviewPath review.json
}
function Save-Evidence($Id,$Evidence) { Save "run-$Id.json" $Evidence; Save-Review }

try {
    (Get-Content "$governance/templates/coverage-policy.yaml" -Raw).
        Replace('status: pending', 'status: approved').Replace('approvedBy: null', 'approvedBy: synthetic-fixture') |
        Set-Content "$root/coverage-policy.yaml"
    [IO.File]::WriteAllText("$root/src/Counter.cs",'return 0;')
    Set-Content "$root/Tests.csproj" '<Project />'
    Set-Content "$root/Test.cs" 'Test source fixture'
    Set-Content "$root/green.log" 'Fixture test executed successfully'
    Set-Content "$root/config.json" '{"stryker-config":{"test-runner":"vstest","coverage-analysis":"off","concurrency":1}}'
    Set-Content "$root/equivalence.md" 'Independent scoped analysis of the observable return-value contract (synthetic).'
    $sourcePins = Get-Pins @('coverage-policy.yaml','src/Counter.cs','Tests.csproj','Test.cs','config.json')
    Save snapshot.json @{schemaVersion=1; baseRevision=('a'*40); inputs=$sourcePins}
    $greenPins = Get-Pins (@($sourcePins.Keys)+@('snapshot.json','green.log'))
    $versions=@{stryker='5.2.0'; compiler='11.0.100'; runtime='10.0.0'; runner='vstest/18.0.2'}
    Save green.json (New-VerificationRecord 'implementation-test' $greenPins 'passed' 'dotnet test' 'green.log' $versions 'GREEN')
    $campaign=@{id='main';kind='acceptance';scope=@('src/Counter.cs');productionRoot='src';testProjects=@('Tests.csproj');testSources=@('Test.cs');
      testBoundary='unit';configuration='config.json';coverageAnalysis='off';runner='vstest';toolVersion='5.2.0';parallelism=1;budgetSeconds=120;command='dotnet stryker'}
    $location=@{start=@{line=1;column=8};end=@{line=1;column=9}}
    $plan=@{schemaVersion=1;acceptanceScope='FEATURE-A';productionScope=@('src/Counter.cs');riskProfile='critical';greenEvidence='green.json';greenGateId='GREEN'
      inputs=(Get-Pins (@($sourcePins.Keys)+@('snapshot.json','green.json')))
      criticalObligations=@(@{id='COUNTER-RANGE';file='src/Counter.cs';mutator='replace';replacement='84';location=$location;acceptedKillingTests=@('CounterTests.RejectsWrongValue')})
      campaigns=@($campaign)}
    Save plan.json $plan

    $mutants = @(0..110 | ForEach-Object {
        @{id=[string]$_; mutatorName='replace'; replacement=[string]$_; location=$location
          status=if ($_ -lt 84) {'Killed'} elseif ($_ -in 84,98) {'CompileError'} elseif ($_ -lt 110) {'Ignored'} else {'Survived'}
          killedBy=if ($_ -lt 84) {@('fixture')} else {@()} }
    })
    $report = @{schemaVersion=2;projectRoot='/snapshot/src';files=@{'/snapshot/src/Counter.cs'=@{source='return 0;';mutants=$mutants}}
      testFiles=@{'/snapshot/Test.cs'=@{source=(Get-Content "$root/Test.cs" -Raw);tests=@(@{id='fixture';name='CounterTests.RejectsWrongValue'})}}}
    Save-Native

    $review=@{schemaVersion=2;snapshotPath='snapshot.json';inputs=@{};dispositions=@()}
    $testRun=@{command='dotnet test --filter FullyQualifiedName=CounterTests.RejectsWrongValue';exitCode=0;trxPath='baseline.trx';logPath='baseline.log';timedOut=$false}
    Write-Trx baseline.trx Passed
    Write-Trx mutant.trx Failed 'Assert.Equal() Failure: expected 0'
    Set-Content "$root/baseline.log" 'Runner completed baseline'
    Set-Content "$root/mutant.log" 'Runner completed mutant'
    Set-Content "$root/compiled.log" 'Compilation succeeded'
    Set-Content "$root/rejected.log" '/snapshot/src/Counter.cs(1,8): error CS0103: Synthetic compiler rejection'
    $dispositions = @(84..108 | ForEach-Object {
        $id=[string]$_
        $status=if ($_ -lt 98) {'killed'} else {'invalid'}
        $bytes=[Text.Encoding]::UTF8.GetBytes("return $id;")
        $record=@{
          schemaVersion=1;producer='fixture-executor'
          candidate=@{file='src/Counter.cs';location=$location;mutator='replace';replacement=$id;original='0';sourceSha256=$sourcePins['src/Counter.cs']}
          inputs=(Get-Pins (@($plan.inputs.Keys)+@('baseline.trx','baseline.log','mutant.trx','mutant.log','compiled.log','rejected.log')))
          toolVersions=@{compiler=$versions.compiler;runtime=$versions.runtime;runner=$versions.runner}
          mutatedSourceSha256=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
          tests=@('CounterTests.RejectsWrongValue');baseline=$testRun
          compilation=@{command='dotnet build';exitCode=if ($status -eq 'killed') {0} else {1};logPath=if ($status -eq 'killed') {'compiled.log'} else {'rejected.log'};timedOut=$false}
        }
        if ($status -eq 'killed') {
            $record.mutant=@{command=$testRun.command;exitCode=1;trxPath='mutant.trx';logPath='mutant.log';timedOut=$false}
        }
        Save "run-$id.json" $record
        $item=@{id=$id;status=$status;evidencePath="run-$id.json";reviewer='fixture-reviewer';reason='Relevant observable assertion or attributable compiler rejection (fixture)'}
        if ($status -eq 'killed') { $item.assertions=@(@{test='CounterTests.RejectsWrongValue';message='Assert.Equal() Failure: expected 0';file='Test.cs';line=1}) }
        $item
    })
    Save-Review
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $measured=Invoke-Measure
    "Synthetic 111-candidate ingestion and scoring elapsed seconds: $([math]::Round($clock.Elapsed.TotalSeconds,3))"
    $clock.Stop()
    if ($measured.nativeScore -ne 98.82 -or $measured.policyScore -ne 98 -or $measured.policyDenominator -ne 100 -or
        $measured.killed -ne 98 -or $measured.supplementalKilled -ne 14 -or $measured.reviewedInvalid -ne 11 -or
        $measured.nativeCandidateCounts.CompileError -ne 2 -or $measured.criticalObligations[0].status -cne 'detected') {
        throw 'Expected independent native and unified denominators and outcomes'
    }
    if ((& $aggregate -ProjectRoot $root -PlanPath plan.json -CampaignEvidence @{ main=@{reportPath='native.json';executionPath='execution.json';reviewPath='review.json'} }).status -cne 'passed') {
        throw 'Integrated reduction did not satisfy approved fixture policy'
    }
    $original=Get-Content "$root/run-84.json" -Raw
    foreach ($negative in @(
        @{fragment='candidate identity'; edit={param($e) $e.candidate.replacement='not the recorded transformation'}},
        @{fragment='candidate identity'; edit={param($e) $e.candidate.sourceSha256='0'*64}},
        @{fragment='Stale artifact'; edit={param($e) $e.inputs['Test.cs']='0'*64}},
        @{fragment='Missing mandatory input'; edit={param($e) $e.inputs.Remove('Tests.csproj')}},
        @{fragment='snapshot'; edit={param($e) $e.mutatedSourceSha256='0'*64}},
        @{fragment='timed out'; edit={param($e) $e.mutant.timedOut=$true}},
        @{fragment='pristine'; edit={param($e) $e.baseline.exitCode=1}},
        @{fragment='Missing pristine'; edit={param($e) $e.baseline.Remove('trxPath')}},
        @{fragment='outside native'; edit={param($e) $e.tests=@('Other.Test')}},
        @{fragment='tool version differs'; edit={param($e) $e.toolVersions.runner='other'}},
        @{fragment='candidate identity'; edit={param($e) $e.candidate.original='different'}},
        @{fragment='candidate identity'; edit={param($e) $e.candidate.location.end.column=10}},
        @{fragment='mutant execution'; edit={param($e) $e.mutant.command='unrelated invocation'}},
        @{fragment='independent'; edit={param($e) $e.producer='fixture-reviewer'}}
    )) {
        $edited=ConvertFrom-Json $original -AsHashtable
        & $negative.edit $edited | Out-Null
        Save-Evidence 84 $edited
        Require-Rejection { Invoke-Measure } $negative.fragment
    }
    [IO.File]::WriteAllText("$root/run-84.json",$original)
    Save-Review
    Require-Rejection {
        Write-Trx mutant.trx Failed 'Test host exited unexpectedly'
        $changed=ConvertFrom-Json $original -AsHashtable
        $changed.inputs['mutant.trx']=(Get-Pins @('mutant.trx'))['mutant.trx']
        Save-Evidence 84 $changed
        Invoke-Measure
    } 'attributable assertion'
    Require-Rejection {
        $message='System.NullReferenceException: Object reference not set'
        Write-Trx mutant.trx Failed $message
        $changed=ConvertFrom-Json $original -AsHashtable
        $changed.inputs['mutant.trx']=(Get-Pins @('mutant.trx'))['mutant.trx']
        $dispositions[0].assertions[0].message=$message
        Save-Evidence 84 $changed
        Invoke-Measure
    } 'attributable assertion'
    $dispositions[0].assertions[0].message='Assert.Equal() Failure: expected 0'
    Write-Trx mutant.trx Failed 'Assert.Equal() Failure: expected 0'
    foreach ($id in 84..97) {
        $entry=Get-Content "$root/run-$id.json" -Raw | ConvertFrom-Json -AsHashtable
        $entry.inputs['mutant.trx']=(Get-Pins @('mutant.trx'))['mutant.trx']
        Save "run-$id.json" $entry
    }
    $duplicate = $dispositions[0].Clone()
    $duplicate.reason='Conflicting second disposition for an already reviewed candidate'
    Save-Review (@($dispositions)+$duplicate)
    Require-Rejection { Invoke-Measure } 'Duplicate'
    Save-Review
    $template=Get-Content "$root/run-84.json" -Raw | ConvertFrom-Json -AsHashtable
    $template.candidate.replacement='110'
    $template.mutatedSourceSha256=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes('return 110;'))).ToLowerInvariant()
    Write-Trx equivalent.trx Passed
    $template.inputs['equivalent.trx']=(Get-Pins @('equivalent.trx'))['equivalent.trx']
    $template.mutant.trxPath='equivalent.trx'
    $template.mutant.exitCode=0
    Save run-110.json $template
    $equivalent=@{id='110';status='equivalent';evidencePath='run-110.json';reviewer='fixture-reviewer';reason='Scoped equivalence with analysis and separate disposition';
      equivalenceAnalysis=@{observableContract='Synthetic observable contract';analysis='Synthetic proof independent of the passing TRX';assumptions=@();limitations=@('Applies only within the approved synthetic fixture')}}
    Save-Review (@($dispositions)+$equivalent)
    $accepted=Invoke-Measure
    if ($accepted.reviewedEquivalent -ne 1 -or $accepted.policyDenominator -ne 99) { throw 'Reviewed equivalent exclusion was not reflected in the policy denominator' }
    $equivalent.equivalenceAnalysis.analysis=' '
    Save-Review (@($dispositions)+$equivalent)
    Require-Rejection { Invoke-Measure } 'requires scoped analysis'

    $template.candidate.replacement='109'
    $template.mutatedSourceSha256=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes('return 109;'))).ToLowerInvariant()
    $template.mutant.Remove('trxPath')
    $template.mutant.exitCode=-1
    $template.mutant.timedOut=$true
    Save run-109.json $template
    $unresolved=@{id='109';status='unresolved';evidencePath='run-109.json';reviewer='fixture-reviewer';reason='Diagnostic run ended before a test completed'}
    Save-Review (@($dispositions)+$unresolved)
    $timed=Invoke-Measure
    if ($timed.policyDenominator -ne 100 -or @($timed.mutants | Where-Object id -CEQ '109')[0].status -cne 'timed-out') { throw 'Timeout gained an exclusion or kill' }
    $template.mutant.timedOut=$false
    Save run-109.json $template
    Save-Review (@($dispositions)+$unresolved)
    if ((Invoke-Measure).status -cne 'blocked') { throw 'Supplemental tool error did not block the campaign' }
    Save-Review
    $recordText = ([IO.File]::ReadAllText("$root/run-84.json")).Insert(1,'"schemaVersion":1,')
    [IO.File]::WriteAllText("$root/run-84.json",$recordText)
    Save-Review
    Require-Rejection { Invoke-Measure } 'Duplicate JSON member'
    [IO.File]::WriteAllText("$root/run-84.json",$original)
    Save-Review
    $extra = $report.files['/snapshot/src/Counter.cs'].mutants[109].Clone()
    $extra.id = 'extra-id'
    $report.files['/snapshot/src/Counter.cs'].mutants += $extra
    Save-Native
    Save-Review
    Require-Rejection { Invoke-Measure } 'Duplicate native candidate identity'
    $report.files['/snapshot/src/Counter.cs'].mutants = $mutants
    Save-Native
    Save-Review
    Add-Content "$root/compiled.log" 'changed'
    Require-Rejection { Invoke-Measure } 'Stale artifact'
    'Supplemental mutation integration and negative regressions passed'
} finally {
    $fullRoot=[IO.Path]::GetFullPath($root)
    if (![string]::Equals((Split-Path -Parent $fullRoot),[IO.Path]::GetTempPath().TrimEnd([IO.Path]::DirectorySeparatorChar),[StringComparison]::OrdinalIgnoreCase) -or
       (Split-Path -Leaf $fullRoot) -notmatch '^supplemental-evidence-[0-9a-f-]{36}$') { throw 'Unexpected fixture cleanup path' }
    Remove-Item -LiteralPath $fullRoot -Recurse -Force
}
