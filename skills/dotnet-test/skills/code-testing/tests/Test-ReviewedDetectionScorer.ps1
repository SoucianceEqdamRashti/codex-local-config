#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$FixtureRoot,
    [Parameter(Mandatory)][string]$Output,
    [string]$SkillsRoot = "$PSScriptRoot/../../../..",
    [switch]$ExpectLegacyRejection,
    [switch]$ProbeTrustOnly
)
$ErrorActionPreference = 'Stop'
$SkillsRoot = (Resolve-Path -LiteralPath $SkillsRoot).Path
$scripts = "$SkillsRoot/dotnet-test/skills/code-testing/scripts"
$gov = "$SkillsRoot/verification-governance"
. "$gov/scripts/Common.ps1"
. "$scripts/SupplementalMutationEvidence.ps1"
$fixture = (Resolve-Path -LiteralPath $FixtureRoot).Path
$summary = Get-Content -LiteralPath "$fixture/summary.json" -Raw | ConvertFrom-Json -AsHashtable
$moduleLayout = $summary['layout'] -cin @('direct','transitive')
$outputRoot = (New-Item -ItemType Directory -Path $Output).FullName
$testFile = 'Fixture.Tests/DetectionTests.cs'
$configuration = 'stryker.json'
$snapshot = 'snapshot.json'
$plan = 'plan.json'
$green = 'green.json'
$native = 'native.json'
$execution = 'native-execution.json'
$reviewPath = 'review.json'
$results = [Collections.Generic.List[object]]::new()
$clock = [Diagnostics.Stopwatch]::StartNew()
$conditions = Get-Content -LiteralPath "$fixture/$($summary.conditions)" -Raw | ConvertFrom-Json -AsHashtable
$sdkLine = @(dotnet --list-sdks | Where-Object { $_.StartsWith("$($conditions.sdk) [", [StringComparison]::Ordinal) })
if ($LASTEXITCODE -ne 0 -or $sdkLine.Count -ne 1 -or $sdkLine[0] -cnotmatch '^([^ ]+) \[(.+)\]$') {
    throw 'The compiler SDK observed during fixture execution is unavailable'
}
$compilerPath = Join-Path $Matches[2] "$($conditions.sdk)/Roslyn/bincore/csc.dll"
$compiler = (dotnet $compilerPath -version | Out-String).Trim()
$runLog = Get-Content -LiteralPath "$fixture/$($summary.baseline.logPath)" -Raw
if ($LASTEXITCODE -ne 0 -or !$compiler -or
    $runLog -cnotmatch 'Microsoft\.Testing\.Platform v[0-9]+ Runner v([0-9.]+)(?:\+[a-f0-9]+)? \([^\r\n]*?\.NET ([0-9.]+)\)') {
    throw 'Expected compiler identity and real xUnit MTP runner banner'
}
$versions = @{stryker='5.2.0'; compiler=$compiler; runtime=$Matches[2]; runner="mtp/xunit.v3/$($Matches[1])"}

function Save($Path,$Value) { $Value | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath (Join-Path $root $Path) }
function Read($Path) { Get-Content -LiteralPath (Join-Path $root $Path) -Raw | ConvertFrom-Json -AsHashtable }
function Pins([string[]]$Paths) {
    $value = [ordered]@{}
    foreach ($path in $Paths) { $value[$path] = Get-Hash $root $path }
    return $value
}
function Copy-Pinned([string]$SourceRoot,[string]$Path,[string]$Sha256) {
    $source = Resolve-Artifact $SourceRoot $Path
    if ((Get-Hash $SourceRoot $Path) -cne $Sha256) { throw "Stale fixture artifact: $Path" }
    $destination = Join-Path $root $Path
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force
    Copy-Item -LiteralPath $source -Destination $destination
}
function Stage($Source) {
    $record = @{command=$Source.command;exitCode=$Source.exitCode;logPath=$Source.logPath;timedOut=$Source.timedOut}
    if ($Source['trxPath']) { $record.trxPath = $Source['trxPath'] }
    return $record
}
function Evidence($Phase,$Status,$Inputs,$Command,$Log,$Gate) {
    @{
        schemaVersion=1; producer='synthetic-native-fixture'; phase=$Phase; inputs=$Inputs
        assumptions=@(); limitations=@('Native intake is synthetic. Literal xUnit MTP observations are actual.')
        blockers=@(); status=$Status; toolVersions=$versions
        commands=@(@{command=$Command;exitCode=0;logPath=$Log})
        gates=@(@{id=$Gate;status=$Status;reason='Fixture provenance binding'})
    }
}
function New-FixtureProject([string]$Label,[string]$Kind,[bool]$Enable,[string]$OmittedFrozenPath,[switch]$ReplaceProbe) {
    $root = (New-Item -ItemType Directory -Path (Join-Path $outputRoot $Label)).FullName
    $variant = $summary.candidateVariants[$Kind]
    $candidate = $variant.candidate
    $sourcePath = $candidate.file
    $productionRoot = (Split-Path $sourcePath -Parent).Replace('\','/')
    foreach ($path in $summary.inputs.Keys) { Copy-Pinned "$fixture/pristine-source" $path $summary.inputs[$path] }
    if ($ReplaceProbe) {
        $probe = Join-Path $root 'probe/MutationModuleProbe.dll'
        [IO.File]::WriteAllBytes($probe, [byte[]]([IO.File]::ReadAllBytes($probe) + 77))
    }
    $policy = (Get-Content -LiteralPath "$gov/templates/coverage-policy.yaml" -Raw).
        Replace('status: pending', 'status: approved').Replace('approvedBy: null', 'approvedBy: fixture-only')
    if ($Enable) {
        $policy = $policy -replace '(?m)^implementationVerification:\r?$',
            ('implementationVerification:' + [Environment]::NewLine + '  allowReviewedExecutionDetections: true')
    }
    Set-Content -LiteralPath (Join-Path $root 'coverage-policy.yaml') -Value $policy -NoNewline
    Save $configuration @{ 'stryker-config'=@{configuration='Release'; 'test-runner'='mtp'; 'coverage-analysis'='perTest'; concurrency=1} }
    $baseline = $summary.reviewedBaselines[$Kind] ?? $summary.baseline
    $pristine = Stage $baseline
    $case = @{id=$summary.caseId;test=$summary.test;testProject=$summary.testProject;baseline=$pristine}
    $observed = @($variant.source,$summary.pristineBuild.logPath,$variant.compilation.logPath,$pristine.logPath,$pristine.trxPath)
    if ($Kind -cin @('assertion','application-exception')) {
        $case.mutant = Stage $(if ($Kind -ceq 'assertion') {$summary.assertion} else {$summary.exception})
        $observed += @($case.mutant.logPath,$case.mutant.trxPath)
    } else {
        $observed += @($summary.deadlineAttempts.logPath)
    }
    foreach ($path in $observed + $summary.conditions) { Copy-Pinned $fixture $path $summary.outputs[$path] }
    $frozen = @($summary.inputs.Keys | Where-Object { $_ -cne $OmittedFrozenPath }) +
        @('coverage-policy.yaml',$configuration,$summary.conditions)
    $source = [IO.File]::ReadAllText((Join-Path $root $sourcePath))
    $canonical = Get-NativeCandidate $candidate $candidate.sourceSha256 $source
    $identity = Get-TextDigest (ConvertTo-Json -InputObject $canonical -Compress -Depth 8)
    $record = @{
        schemaVersion=2;platform='mtp';producer='actual-fixture-observations';candidate=$candidate
        tests=@($summary.test);testCases=@($case)
        toolVersions=@{compiler=$versions.compiler;runtime=$versions.runtime;runner=$versions.runner}
        pristineCompilation=Stage $summary.pristineBuild;compilation=Stage $variant.compilation
        mutatedSourcePath=$variant.source;mutatedSourceSha256=Get-Hash $root $variant.source
    }
    $literal = 'literal.json'
    $disposition = @{
        id='toy';status='killed';evidencePath=$literal;reviewer='fixture-independent-review'
        reason='The predeclared arithmetic operation changes only in the isolated mutant.'
    }
    $nativeStatus = if ($Kind -ceq 'nontermination') {'Timeout'} else {'Ignored'}
    if ($Kind -ceq 'assertion') {
        $line = [regex]::Match($summary.assertion.selectedResult.stack,'DetectionTests\.cs:line (\d+)').Groups[1].Value
        $disposition.assertions = @(@{
            test=$summary.test;caseId=$summary.caseId;message=$summary.assertion.selectedResult.message;file=$testFile;line=[int]$line
        })
    }
    if ($Kind -cne 'assertion' -or $moduleLayout) {
        $mechanism = if ($Kind -ceq 'assertion') { 'assertion-failure' }
            elseif ($Kind -ceq 'nontermination' -and $Label -ceq 'attributed-timeout') { $Label } else { $Kind }
        $disposition.detectionMechanism = $mechanism
        $detectionPath = 'detection-plan.json'
        $record.reviewedExecution = @{planPath=$detectionPath}
        $observerPlan = $summary.observerPlans[$Kind]
        Copy-Pinned $fixture $observerPlan $summary.outputs[$observerPlan]
        $detection = Read $observerPlan
        if ($detection.candidateIdentity -cne $identity) { throw 'Producer candidate differs from the native canonical identity' }
        if ($mechanism -ceq $detection.mechanism) {
            # Preserve the exact bytes that the actual observer read before execution.
            $detectionPath = $observerPlan
        } else {
            # The same two observations also exercise deadline-only admission in a separate synthetic authority plan.
            $detection.mechanism = $mechanism
            $detection.Remove('progressEvidencePath')
            Save $detectionPath $detection
        }
        $record.reviewedExecution.planPath = $detectionPath
        if ($mechanism -ceq 'nontermination') {
            $progressPath = $detection.progressEvidencePath
            Copy-Pinned $fixture $progressPath $summary.outputs[$progressPath]
            $observed += $progressPath
        }
        $index = 0
        $mutantObservations = switch ($Kind) {
            'application-exception' { $summary.exception }
            'assertion' { $summary.assertion }
            default { $summary.deadlineAttempts }
        }
        $paths = @(
            foreach ($attempt in @($baseline)+@($mutantObservations)) {
                if (!$attempt.applicationExited) { throw 'Fixture did not observe process cleanup' }
                $observationPath = $attempt.observationPath
                Copy-Pinned $fixture $observationPath $summary.outputs[$observationPath]
                $observation = Read $observationPath
                $assembly = $observation.assemblyEvidencePath
                Copy-Pinned $fixture $assembly $summary.outputs[$assembly]
                $observed += $assembly
                if ($moduleLayout) {
                    foreach ($path in @($observation.productionModule.assemblyEvidencePath,$observation.productionModule.pdbEvidencePath)) {
                        Copy-Pinned $fixture $path $summary.outputs[$path]
                        $observed += $path
                    }
                }
                $path = "attempt-$index.json"
                Copy-Item -LiteralPath (Join-Path $root $observationPath) -Destination (Join-Path $root $path)
                $index++
                $path
            }
        )
        $observed += $paths
        $record.reviewedExecution.attemptPaths = $paths
        $frozen += $detectionPath
    }
    Save $snapshot @{schemaVersion=1;baseRevision=('a'*40);inputs=(Pins $frozen)}
    $frozen += $snapshot
    Save $green (Evidence 'implementation-test' 'passed' (Pins ($frozen + $pristine.logPath)) $pristine.command $pristine.logPath 'GREEN')
    $campaign = @{
        id='fixture-mtp';kind='acceptance';configuration=$configuration;command='dotnet stryker --fixture'
        runner='mtp';coverageAnalysis='perTest';parallelism=1;budgetSeconds=120;toolVersion=$versions.stryker
        productionRoot=$productionRoot;scope=@($sourcePath);testBoundary='unit'
        testProjects=@($summary.testProject);testSources=@($testFile)
    }
    Save $plan @{
        schemaVersion=1;acceptanceScope='REVIEWED-DETECTION-FIXTURE';productionScope=$campaign.scope;riskProfile='critical'
        greenEvidence=$green;greenGateId='GREEN';inputs=(Pins ($frozen + $green));campaigns=@($campaign)
        criticalObligations=@(@{
            id='ARITHMETIC';file=$sourcePath;mutator=$candidate.mutator;location=$candidate.location
            replacement=$candidate.replacement;acceptedKillingTests=@($summary.test)
        })
    }
    Save $native @{
        schemaVersion=2;projectRoot="/synthetic/$productionRoot"
        files=@{"/synthetic/$sourcePath"=@{source=$source;mutants=@(@{
            id='toy';mutatorName=$candidate.mutator;replacement=$candidate.replacement;location=$candidate.location
            status=$nativeStatus;killedBy=@();coveredBy=@($summary.caseId)
        })}}
        testFiles=@{"/synthetic/$testFile"=@{
            source=[IO.File]::ReadAllText((Join-Path $root $testFile));tests=@(@{id=$summary.caseId;name=$summary.test})
        }}
    }
    $log = 'native.log'
    Set-Content -LiteralPath (Join-Path $root $log) @(
        'Version: 5.2.0', '[00:00:00 INF] 1 mutants created',
        '[00:00:01 INF] Time Elapsed 00:00:01', '[00:00:01 INF] The final mutation score is 100 %'
    )
    Save $execution (Evidence 'implementation-mutation' 'pending' (Pins ($frozen + @($green,$plan,$native,$log))) $campaign.command $log 'MUTATE')
    $record.inputs = Pins ($frozen + $observed)
    Save $literal $record
    Save $reviewPath @{
        schemaVersion=2;snapshotPath=$snapshot;inputs=(Pins @($plan,$native,$execution,$literal));dispositions=@($disposition)
    }
    return @{
        ProjectRoot=$root;PlanPath=$plan;CampaignId=$campaign.id;ReportPath=$native;ExecutionPath=$execution;ReviewPath=$reviewPath
    }
}
function Invoke-FixtureMeasure($Parameters) { & "$scripts/Measure-StrykerMutation.ps1" @Parameters }
function Reject([string]$Case,[scriptblock]$Action,[string]$Expected) {
    try { & $Action | Out-Null } catch {
        if ($_.Exception.Message -notlike "*$Expected*") { throw }
        $results.Add(@{case=$Case;result='rejected';diagnostic=$_.Exception.Message})
        return
    }
    throw "Accepted malformed evidence for $Case"
}
function Assert-UntrustedFrozenProbeRejected {
    $differentProbe = New-FixtureProject 'different-probe-bytes' 'nontermination' $true -ReplaceProbe
    Reject 'FrozenProbeMustMatchReviewedCompanion' { Invoke-FixtureMeasure $differentProbe } 'reviewed tooling companion'
}
function Check-MutatedEvidence([string]$Case,[string]$Target,[scriptblock]$Change,[string]$Expected,[switch]$PreserveOldHash) {
    $path = 'literal.json'
    $review = Read $reviewPath
    $record = Read $path
    $savedReview = [IO.File]::ReadAllBytes((Join-Path $root $reviewPath))
    $savedRecord = [IO.File]::ReadAllBytes((Join-Path $root $path))
    $savedTarget = if ($Target) { [IO.File]::ReadAllBytes((Join-Path $root $Target)) }
    try {
        if ($Target) {
            & $Change $Target
            if (!$PreserveOldHash) { $record.inputs[$Target] = Get-Hash $root $Target }
        } else {
            & $Change $record
        }
        Save $path $record
        $review.inputs[$path] = Get-Hash $root $path
        Save $reviewPath $review
        Reject $Case { Invoke-FixtureMeasure $parameters } $Expected
    } finally {
        [IO.File]::WriteAllBytes((Join-Path $root $reviewPath), $savedReview)
        [IO.File]::WriteAllBytes((Join-Path $root $path), $savedRecord)
        if ($Target) { [IO.File]::WriteAllBytes((Join-Path $root $Target), $savedTarget) }
    }
}

function Rewrite-LoadEvent([string]$LogPath,[scriptblock]$Transform) {
    $path = Join-Path $root $LogPath
    $prefix = 'MUTATION-MODULE '
    $lines = @([IO.File]::ReadAllLines($path))
    $encoded = @($lines | Where-Object { $_.StartsWith($prefix, [StringComparison]::Ordinal) })
    if ($encoded.Count -ne 1) { throw 'Expected one actual module load line' }
    $event = ConvertFrom-Json -InputObject $encoded[0].Substring($prefix.Length) -AsHashtable
    $new = & $Transform $event
    $rewritten = @(
        foreach ($line in $lines) {
            if ($line -cne $encoded[0]) { $line }
            elseif ($new) {
                foreach ($entry in $new) { $prefix + (ConvertTo-Json -InputObject $entry -Compress) }
            }
        }
    )
    [IO.File]::WriteAllLines($path, [string[]]$rewritten)
}

try {
    if ($ProbeTrustOnly) {
        if (!$moduleLayout -or $ExpectLegacyRejection) { throw 'A focused probe-trust check requires a current reference fixture' }
        Assert-UntrustedFrozenProbeRejected
        return
    }
    $parameters = New-FixtureProject 'nontermination' 'nontermination' (!$ExpectLegacyRejection -or $moduleLayout)
    $root = $parameters.ProjectRoot
    if ($ExpectLegacyRejection) {
        if ($moduleLayout) {
            Reject 'LegacyRejectedSeparateProductionAssembly' { Invoke-FixtureMeasure $parameters } 'one project assembly'
            return
        }
        $schemas = "$SkillsRoot/dotnet-test/skills/code-testing/schemas"
        foreach ($link in @(@('review.json','mutation-dispositions'),@('literal.json','supplemental-mutation-run'))) {
            $diagnostics = @()
            $validation = @{LiteralPath=(Join-Path $root $link[0]);SchemaFile="$schemas/$($link[1]).schema.json"}
            $admitted = Test-Json @validation -ErrorVariable diagnostics -ErrorAction SilentlyContinue
            if ($admitted -or !$diagnostics.Count) { throw "Legacy contract accepted reviewed timeout evidence: $($link[0])" }
            $results.Add(@{case=$link[1];result='legacy-contract-rejected';diagnostic=[string]$diagnostics[0]})
        }
        return
    }
    $raw = $parameters.Clone()
    $raw.Remove('ReviewPath')
    $before = Invoke-FixtureMeasure $raw
    if ($before.killed -ne 0 -or $before.policyDenominator -ne 1 -or $before.mutants[0].status -cne 'timed-out') {
        throw 'An unexplained native timeout must remain undetected'
    }
    $results.Add(@{case='UnexplainedNativeTimeout';result='counted-undetected'})
    foreach ($mechanism in 'nontermination','attributed-timeout','assertion-failure','application-exception') {
        $kind = switch ($mechanism) {
            'attributed-timeout' {'nontermination'}
            'assertion-failure' {'assertion'}
            default {$mechanism}
        }
        $positive = if ($mechanism -ceq 'nontermination') {$parameters} else {
            New-FixtureProject $mechanism $kind ($moduleLayout -or $mechanism -cne 'assertion-failure')
        }
        $root = $positive.ProjectRoot
        $measured = Invoke-FixtureMeasure $positive
        if ($measured.status -cne 'measured' -or $measured.killed -ne 1 -or $measured.policyDenominator -ne 1 -or
            $measured.mutants[0].detectionMechanism -cne $mechanism -or $measured.criticalObligations[0].status -cne 'detected') {
            throw "Expected one reviewed $mechanism detection and its mandatory fixture obligation"
        }
        Save 'admitted.json' $measured
        $results.Add(@{case=$mechanism;result='admitted'})
    }
    $root = $parameters.ProjectRoot
    if ($moduleLayout) {
        $pristineAttempt = Read 'attempt-0.json'
        $firstMutant = Read 'attempt-1.json'
        $repeatMutant = Read 'attempt-2.json'
        if ($pristineAttempt.assemblySha256 -cne $firstMutant.assemblySha256 -or
            $firstMutant.assemblySha256 -cne $repeatMutant.assemblySha256 -or
            $pristineAttempt.productionModule.sha256 -ceq $firstMutant.productionModule.sha256 -or
            $firstMutant.productionModule.sha256 -cne $repeatMutant.productionModule.sha256 -or
            $firstMutant.productionModule.loadedPath -ceq $firstMutant.productionModule.builtAssembly) {
            throw 'Expected identical test host bytes, a changed target module, and a copied target loaded from test output'
        }
        $results.Add(@{case='UnchangedHostAndChangedCopiedProductionModule';result='admitted'})
    }
    Check-MutatedEvidence 'UnexplainedSingleDeadline' '' { param($r) $r.reviewedExecution.attemptPaths = @($r.reviewedExecution.attemptPaths[0..1]) } '3 separately supervised observations'
    Check-MutatedEvidence 'MissingPristineControl' '' { param($r) $r.testCases[0].baseline.Remove('trxPath') } 'TRX evidence'
    Check-MutatedEvidence 'UnsuccessfulPristineControl' '' { param($r) $r.testCases[0].baseline.exitCode = 2 } 'exit code'
    Check-MutatedEvidence 'UnsuccessfulMutantCompilation' '' { param($r) $r.compilation.exitCode = 1 } 'Incompatible supplemental mutant execution'
    Check-MutatedEvidence 'SlowOtherwiseCorrectPristine' 'attempt-0.json' {
        param($p) $a = Read $p; $a.elapsedMs = $a.boundMs; Save $p $a
    } 'finish successfully within the same bound'
    Check-MutatedEvidence 'IncompatibleMutantEnvironment' 'attempt-1.json' {
        param($p) $a = Read $p; $a.conditionsSha256 = 'b'*64; Save $p $a
    } 'matched execution conditions'
    Check-MutatedEvidence 'MismatchedCandidateIdentity' 'attempt-1.json' {
        param($p) $a = Read $p; $a.candidateIdentity = 'e'*64; Save $p $a
    } 'matched execution conditions'
    Check-MutatedEvidence 'DuplicateAttemptIdentity' 'attempt-2.json' {
        param($p) $a = Read $p; $a.attemptId = (Read 'attempt-1.json').attemptId; Save $p $a
    } 'Duplicate supervised execution identity'
    Check-MutatedEvidence 'UnverifiedProcessCleanup' 'attempt-2.json' {
        param($p) $a = Read $p; $a.applicationExited = $false; Save $p $a
    } 'process cleanup'
    Check-MutatedEvidence 'MismatchedObservedAssembly' 'attempt-2.json' {
        param($p) $a = Read $p; $a.assemblySha256 = 'f'*64; Save $p $a
    } 'matched execution conditions, assembly'
    if (!$moduleLayout) {
        Check-MutatedEvidence 'MutantEvidenceReusesPristineAssemblyBytes' 'attempt-1.json' {
            param($p)
            $a = Read $p
            $control = Read 'attempt-0.json'
            $a.assemblyEvidencePath = $control.assemblyEvidencePath
            $a.assemblySha256 = $control.assemblySha256
            Save $p $a
        } 'distinct compiled'
    }
    Check-MutatedEvidence 'StaleApplicationLog' 'nontermination-1.log' {
        param($p) Add-Content -LiteralPath (Join-Path $root $p) 'late appended bytes'
    } 'stale' -PreserveOldHash
    Check-MutatedEvidence 'MissingApplicationEntry' 'nontermination-1.log' {
        param($p) Set-Content -LiteralPath (Join-Path $root $p) 'Fixture did not emit an entry marker.'
    } 'lacks application entry'
    Check-MutatedEvidence 'RunnerStartupFailure' 'nontermination-1.log' {
        param($p) Set-Content -LiteralPath (Join-Path $root $p) 'Test runner failed to start'
    } 'runner, infrastructure or cancellation'
    Check-MutatedEvidence 'DatabaseInfrastructureFailureAfterEntry' 'nontermination-1.log' {
        param($p) Add-Content -LiteralPath (Join-Path $root $p) 'PostgreSQL connection refused'
    } 'runner, infrastructure or cancellation'
    Check-MutatedEvidence 'ExternalCancellationAfterEntry' 'nontermination-1.log' {
        param($p) Add-Content -LiteralPath (Join-Path $root $p) 'Execution cancelled'
    } 'runner, infrastructure or cancellation'
    Check-MutatedEvidence 'ContradictoryCompletedMutation' 'nontermination-1.log' {
        param($p) Add-Content -LiteralPath (Join-Path $root $p) 'fixture:compute-completed'
    } 'application completion'
    Check-MutatedEvidence 'MissingDeterministicProgressEvidence' '' { param($r) $r.inputs.Remove('progress.json') } 'progress.json'
    if ($moduleLayout) {
        Check-MutatedEvidence 'MissingProductionModule' 'attempt-1.json' {
            param($p) $a = Read $p; $a.Remove('productionModule'); Save $p $a
        } 'production module'
        Check-MutatedEvidence 'MissingRuntimeLoadEvent' 'nontermination-1.log' {
            param($p) Rewrite-LoadEvent $p { param($e) }
        } 'module load event'
        Check-MutatedEvidence 'DuplicateRuntimeLoadEvent' 'nontermination-1.log' {
            param($p) Rewrite-LoadEvent $p { param($e) @($e,$e) }
        } 'module load event'
        Check-MutatedEvidence 'RuntimeLoadFromAnotherProcess' 'nontermination-1.log' {
            param($p) Rewrite-LoadEvent $p { param($e) $e.pid += 1; $e }
        } 'module load event'
        Check-MutatedEvidence 'RuntimeLoadHashMismatch' 'nontermination-1.log' {
            param($p) Rewrite-LoadEvent $p { param($e) $e.sha256 = 'f' * 64; $e }
        } 'module load event'
        Check-MutatedEvidence 'RuntimeLoadMvidMismatch' 'nontermination-1.log' {
            param($p) Rewrite-LoadEvent $p { param($e) $e.mvid = '11111111-1111-4111-8111-111111111111'; $e }
        } 'module load event'
        Check-MutatedEvidence 'RuntimeLoadEventAfterApplicationEntry' 'nontermination-1.log' {
            param($p)
            $path = Join-Path $root $p
            $lines = [IO.File]::ReadAllLines($path)
            $event = @($lines | Where-Object { $_ -clike 'MUTATION-MODULE *' })
            if ($event.Count -ne 1) { throw 'Expected one actual module load line' }
            $reordered = @($lines | Where-Object { $_ -cne $event[0] }) + $event
            [IO.File]::WriteAllLines($path, [string[]]$reordered)
        } 'must precede application entry'
        Check-MutatedEvidence 'StartupHookAttestationError' 'nontermination-1.log' {
            param($p)
            $appPid = (Read 'attempt-1.json').applicationPid
            Add-Content -LiteralPath (Join-Path $root $p) "MUTATION-MODULE-ERROR $appPid"
        } 'probe reported an error'
        Check-MutatedEvidence 'RuntimeLoadOutsideReviewedOutput' 'attempt-1.json' {
            param($p) $a = Read $p; $a.productionModule.loadedPath = 'C:/unrelated/Fixture.Target.dll'; Save $p $a
        } 'configured output'
        Check-MutatedEvidence 'MissingProductionBuildLogOutput' 'nontermination-build.log' {
            param($p)
            $path = Join-Path $root $p
            [IO.File]::WriteAllLines($path, [string[]]@([IO.File]::ReadAllLines($path) |
                Where-Object { $_ -cnotmatch '^\s*Fixture\.Target ->' }))
        } 'Build log does not identify'

        $mutantModule = (Read 'attempt-1.json').productionModule
        $pristineModule = (Read 'attempt-0.json').productionModule
        foreach ($evidencePath in $mutantModule.assemblyEvidencePath,$mutantModule.pdbEvidencePath) {
            Check-MutatedEvidence "StaleProductionEvidence-$evidencePath" $evidencePath {
                param($p)
                $path = Join-Path $root $p
                [IO.File]::WriteAllBytes($path, [byte[]]([IO.File]::ReadAllBytes($path) + 77))
            } 'stale' -PreserveOldHash
        }
        Check-MutatedEvidence 'ProductionPdbDoesNotBindToObservedPe' 'attempt-1.json' {
            param($p) $a = Read $p; $a.productionModule.pdbEvidencePath = $pristineModule.pdbEvidencePath; Save $p $a
        } 'Portable PDB identity'
        Check-MutatedEvidence 'RehashedPdbBytesStillFailCompiledPeChecksum' $mutantModule.pdbEvidencePath {
            param($p)
            $path = Join-Path $root $p
            [IO.File]::WriteAllBytes($path, [byte[]]([IO.File]::ReadAllBytes($path) + 77))
        } 'Portable PDB checksum'

        $candidate = (Read 'literal.json').candidate
        $candidateSource = ($mutantModule.builtAssembly -replace '/Fixture\.Target/bin/.*$','') + "/$($candidate.file)"
        Reject 'CompiledModuleSourceChecksumDoesNotMatchClaimedSource' {
            $pe = Join-Path $root $mutantModule.assemblyEvidencePath
            $pdb = Join-Path $root $mutantModule.pdbEvidencePath
            Assert-CompiledMutationSource $pe $pdb 'Fixture.Target' $mutantModule.mvid $candidateSource ('1' * 64)
        } 'Portable PDB source checksum'

        $probePath = (Read 'nontermination-observer-plan.json').productionModule.probePath
        $withoutProbe = New-FixtureProject 'without-probe-pin' 'nontermination' $true $probePath
        Reject 'ModuleProbeMustBeFrozen' { Invoke-FixtureMeasure $withoutProbe } "Missing mandatory input: $probePath"
        $projectReference = if ($summary.layout -ceq 'transitive') {'Fixture.Bridge/Fixture.Bridge.csproj'} else {
            'Fixture.Target/Fixture.Target.csproj'
        }
        $withoutProject = New-FixtureProject 'without-project-pin' 'nontermination' $true $projectReference
        Reject 'ReferencedProjectMustBeFrozen' { Invoke-FixtureMeasure $withoutProject } "Missing mandatory input: $projectReference"
        Assert-UntrustedFrozenProbeRejected
    }
    $withoutOptIn = New-FixtureProject 'without-opt-in' 'nontermination' $false
    Reject 'ReviewedDetectionRequiresPolicyOptIn' { Invoke-FixtureMeasure $withoutOptIn } 'require approved policy'
} finally {
    [ordered]@{elapsedSeconds=$clock.Elapsed.TotalSeconds;cases=@($results)} |
        ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $outputRoot 'results.json')
    "Reviewed mutation regression recorded $($results.Count) cases."
}
