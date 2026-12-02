#requires -Version 7.4

function Read-StrykerCampaign($Campaign, [string]$ReportPath, [string]$ExecutionPath, [string[]]$AdditionalInputs = @(), [switch]$IsRecovery) {
    $null = & "$governance/Test-VerificationEvidence.ps1" -ProjectRoot $ProjectRoot -Path (Resolve-Artifact $ProjectRoot $ExecutionPath) -RequiredInputs (@($plan.inputs.Keys) + @($PlanPath,$ReportPath) + $AdditionalInputs)
    $execution = Read-LocalJson $ExecutionPath ''
    $commands = @($execution.commands | Where-Object command -CEQ $campaign.command)
    if ($commands.Count -ne 1 -or $execution.toolVersions.stryker -cne $campaign.toolVersion -or $execution.phase -cne 'implementation-mutation') {
        throw 'Execution command, Stryker version, or phase differs from the plan'
    }
    $command = $commands[0]
    Assert-Hashes $execution.inputs $ProjectRoot @($command.logPath)
    if ($command.exitCode -ne 0) {
        [pscustomobject]@{ blockedReason='The recorded Stryker process returned a nonzero exit code.' }
        return
    }

    $report = Read-LocalJson $ReportPath ''
    if ($report.schemaVersion -ne 2 -or $report.files -isnot [System.Collections.IDictionary]) {
        throw 'Unsupported Stryker report schema'
    }
    $log = Get-Content -LiteralPath (Resolve-Artifact $ProjectRoot $command.logPath) -Raw
    $versionLines = [regex]::Matches($log, '(?m)^Version:[ \t]+([0-9.]+)[ \t\r]*$')
    $generated = [regex]::Matches($log, '(?m)\][ \t]+([0-9]+)[ \t]+mutants created[ \t\r]*$')
    $native = [regex]::Matches($log, '(?m)\][ \t]+The final mutation score is[ \t]+([0-9]+(?:[.,][0-9]{1,2})?)[ \t]*%[ \t\r]*$')
    $noScore = [regex]::Matches($log, '(?m)\][ \t]+Stryker was unable to calculate a mutation score[ \t\r]*$')
    $elapsed = [regex]::Matches($log, '(?m)\][ \t]+Time Elapsed[ \t]+([0-9:.]+)[ \t\r]*$')
    if ($versionLines.Count -ne 1 -or $versionLines[0].Groups[1].Value -cne $campaign.toolVersion -or
        $generated.Count -ne 1 -or $elapsed.Count -ne 1 -or
        ($native.Count -ne 1 -and (-not $IsRecovery -or $native.Count -ne 0 -or $noScore.Count -ne 1)) -or
        ($native.Count -eq 1 -and $noScore.Count)) {
        throw 'Missing or ambiguous completed Stryker 5.2.0 log evidence'
    }
    $nativeScore = if ($native.Count) { [double]::Parse($native[0].Groups[1].Value.Replace(',','.'), [Globalization.CultureInfo]::InvariantCulture) }
    if ($nativeScore -gt 100) { throw 'Invalid native Stryker score' }
    $elapsedSeconds = [TimeSpan]::Parse($elapsed[0].Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture).TotalSeconds
    $total = 0
    foreach ($path in $report.files.Keys) { $total += @($report.files[$path].mutants).Count }
    if ($total -ne [int]$generated[0].Groups[1].Value) { throw 'Stryker candidate count differs from the pinned completion log' }

    $sourceRoot = $report.projectRoot.Replace('\','/').TrimEnd('/')
    $sourceRootSuffix = "/$($campaign.productionRoot)"
    if ($sourceRoot -notmatch '^(?:/|[A-Za-z]:/)' -or
        -not $sourceRoot.EndsWith($sourceRootSuffix, [StringComparison]::Ordinal)) {
        throw 'Stryker project root is inconsistent with the planned snapshot layout'
    }
    $snapshotPrefix = $sourceRoot.Substring(0, $sourceRoot.Length - $sourceRootSuffix.Length) + '/'
    $namesById = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    $testIdentities = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $reportedTestFiles = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($key in $report.testFiles.Keys) {
        $testFile = $report.testFiles[$key]
        if (-not $testFile.tests.Count) { continue }
        $path = $key.Replace('\','/')
        if (-not $path.StartsWith($snapshotPrefix, [StringComparison]::Ordinal)) {
            throw "Stryker test file is outside the planned snapshot: $path"
        }
        $file = $path.Substring($snapshotPrefix.Length)
        Assert-ArtifactPath $file
        if (!$reportedTestFiles.Add($file)) { throw "Duplicate report test source: $file" }
        if ($file -cnotin $campaign.testSources -or
            $testFile.source -cne [IO.File]::ReadAllText((Resolve-Artifact $ProjectRoot $file))) {
            throw "Stryker test source differs from planned file: $file"
        }
        foreach ($test in $testFile.tests) {
            if ([string]::IsNullOrWhiteSpace($test.id) -or [string]::IsNullOrWhiteSpace($test.name) -or
                $namesById.ContainsKey($test.id)) { throw 'Conflicting Stryker test identity' }
            $namesById[$test.id] = $test.name
            $testIdentities[$test.id] = @{ file=$file; name=$test.name; location=$test['location'] }
        }
    }
    if (-not $namesById.Count) { throw 'Stryker report contains no attributable tests' }
    $prefix = $sourceRoot + '/'
    $statusMap = @{
        Killed='killed'; Survived='survived'; NoCoverage='no-coverage'; Timeout='timed-out'
        CompileError='unresolved'; Ignored='unresolved'; Pending='unresolved'; RuntimeError='tool-error'
    }
    $mappedFiles = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $candidateKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $nativeIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $rows = @(
        foreach ($key in $report.files.Keys) {
            $path = $key.Replace('\','/')
            if (-not $path.StartsWith($prefix, [StringComparison]::Ordinal)) { throw "Stryker production file is outside the report root: $path" }
            $file = "$($campaign.productionRoot)/$($path.Substring($prefix.Length))"
            Assert-ArtifactPath $file
            if ($file -cnotin $campaign.scope) {
                if (@($report.files[$key].mutants | Where-Object status -CNotIn @('Ignored','CompileError')).Count) {
                    throw "Stryker executed candidates outside the planned scope: $file"
                }
                continue
            }
            if (!$mappedFiles.Add($file)) { throw "Duplicate report source: $file" }
            $source = $report.files[$key]
            if ($source.source -cne [IO.File]::ReadAllText((Resolve-Artifact $ProjectRoot $file))) { throw "Stryker report source differs from planned file: $file" }
            foreach ($mutant in $source.mutants) {
                if ([string]::IsNullOrWhiteSpace($mutant.id) -or !$nativeIds.Add([string]$mutant.id)) {
                    throw 'Missing or duplicate native candidate ID'
                }
                if (-not $statusMap.ContainsKey($mutant.status)) { throw "Unknown Stryker status: $($mutant.status)" }
                $row = @{
                    id=[string]$mutant.id; file=$file; mutator=$mutant.mutatorName; replacement=$mutant.replacement; location=$mutant.location
                    nativeStatus=$mutant.status; status=$statusMap[$mutant.status]; critical=$false
                    killingTestIds=@($mutant['killedBy'] | Where-Object { $null -ne $_ })
                    coveringTestIds=@($mutant['coveredBy'] | Where-Object { $null -ne $_ })
                    killingTests=@(foreach ($id in $mutant['killedBy']) { if ($namesById.ContainsKey($id)) { $namesById[$id] } })
                }
                if ($mutant['statusReason']) { $row.nativeStatusReason = $mutant['statusReason'] }
                if ($mutant.status -ceq 'Killed') {
                    if ($row['nativeStatusReason'] -match $script:MutationInfrastructureFailure) {
                        $row.status = 'tool-error'
                        $row.creditWithheldReason = 'Native report identifies an infrastructure failure.'
                    } else { $row.detectionMechanism = 'native-unspecified' }
                } elseif ($mutant.status -ceq 'Timeout' -and $allowNativeTimeoutCredit) {
                    if ($row['nativeStatusReason'] -match $script:MutationInfrastructureFailure) {
                        $row.status = 'tool-error'
                        $row.creditWithheldReason = 'Native report identifies an infrastructure failure.'
                    } elseif ($row.killingTestIds.Count -or @($row.coveringTestIds | Where-Object {
                        $_ -cne '*' -and !$namesById.ContainsKey($_)
                    }).Count) {
                        throw "Invalid native timeout test attribution: $($row.id)"
                    } elseif ($elapsedSeconds -le $Campaign.budgetSeconds -and $execution.status -cin @('passed','pending') -and !$execution.blockers.Count) {
                        # The unified scorer uses killed for admitted detections, including supplemental deadlines.
                        $row.status = 'killed'
                        $row.detectionMechanism = 'native-timeout'
                    } else {
                        $row.creditWithheldReason = 'Native execution is blocked or exceeded its approved campaign budget.'
                    }
                }
                $row.candidate = Get-NativeCandidate $row $plan.inputs[$file] $source.source
                $row.candidateIdentity = Get-TextDigest (ConvertTo-Json -InputObject $row.candidate -Depth 8 -Compress)
                if (!$candidateKeys.Add($row.candidateIdentity)) { throw "Duplicate native candidate identity: $($row.id)" }
                $row
            }
        }
    )
    foreach ($file in $campaign.scope) {
        if (-not $mappedFiles.Contains($file)) { throw "Planned production file missing from report: $file" }
    }
    if (-not $rows.Count) { throw 'No candidates for the planned scope' }
    if (!$native.Count -and @($rows | Where-Object nativeStatus -CIn @('Killed','Survived','Timeout','NoCoverage')).Count) {
        throw 'Stryker no-score result contradicts its runnable candidates'
    }

    [pscustomobject]@{
        blockedReason=$null; execution=$execution; namesById=$namesById; testIdentities=$testIdentities; rows=$rows
        nativeScore=$nativeScore; elapsedSeconds=$elapsedSeconds; logPath=$command.logPath
    }
}

# Compare JSON objects by field identity rather than serialization order.
function Test-OrdinalValueEqual($Left, $Right) {
    if ($Left -is [System.Collections.IDictionary]) {
        if ($Right -isnot [System.Collections.IDictionary] -or $Left.Count -ne $Right.Count) { return $false }
        foreach ($key in $Left.Keys) {
            if ($key -cnotin $Right.Keys -or !(Test-OrdinalValueEqual $Left[$key] $Right[$key])) { return $false }
        }
        return $true
    }
    if ($Left -is [System.Collections.IList]) {
        if ($Right -isnot [System.Collections.IList] -or $Left.Count -ne $Right.Count) { return $false }
        for ($i=0; $i -lt $Left.Count; $i++) {
            if (!(Test-OrdinalValueEqual $Left[$i] $Right[$i])) { return $false }
        }
        return $true
    }
    if ($null -eq $Left -or $null -eq $Right) { return $null -eq $Left -and $null -eq $Right }
    return $Left.GetType() -eq $Right.GetType() -and $Left -ceq $Right
}

function Get-StrykerRecoveryCommandShape($Campaign) {
    # Here only configuration and output destinations may differ, and selection belongs inside the pinned JSON.
    $argument = '(?:"[^"\r\n]+"|''[^''\r\n]+''|[^\s"'';&|<>]+)'
    $pattern = '^ *(?<tool>dotnet stryker|' + $argument + ') +--config-file +(?<config>' + $argument +
        ')(?: +--output +' + $argument + ')?(?<options>(?: +--(?:skip-version-check|break-on-initial-test-failure|log-to-file|diag))*) *$'
    $match = [regex]::Match($Campaign.command, $pattern)
    if (!$match.Success -or $Campaign.command -match '[\r\n;&|<>`$]') {
        throw 'Recovery requires a config-driven Stryker command without CLI configuration overrides'
    }
    $tool = $match.Groups['tool'].Value.Trim([char[]]@('"',"'")).Replace('\','/')
    if ($tool -cne 'dotnet stryker' -and $tool -cnotmatch '(?:^|/)dotnet-stryker(?:\.exe)?$') {
        throw 'Recovery requires a native Stryker command'
    }
    $argumentPath = $match.Groups['config'].Value.Trim([char[]]@('"',"'")).Replace('\','/')
    $projectDirectory = if ($Campaign.testProjects.Count -eq 1) {
        (Split-Path -Parent $Campaign.testProjects[0]).Replace('\','/')
    }
    $localConfig = if ($projectDirectory -and $Campaign.configuration.StartsWith("$projectDirectory/",[StringComparison]::Ordinal)) {
        $Campaign.configuration.Substring($projectDirectory.Length + 1)
    }
    if ($argumentPath -cne $Campaign.configuration -and (!$localConfig -or $argumentPath -cne $localConfig)) {
        throw "Stryker recovery command does not select the pinned configuration: $($Campaign.configuration)"
    }
    return "$tool $($match.Groups['options'].Value.Trim() -replace ' +',' ')"
}

function Test-StrykerRecoveryPlan($Primary, $Recoveries, [string]$EnvironmentPath) {
    $environment = Read-LocalJson $EnvironmentPath 'mutation-recovery-environment'
    Assert-Hashes $environment.dependencyInputs $ProjectRoot @($environment.dependencyInputs.Keys)
    foreach ($path in $environment.dependencyInputs.Keys) {
        if ($path -ceq $EnvironmentPath -or $environment.dependencyInputs[$path] -cne $plan.inputs[$path]) {
            throw "Recovery dependency is not pinned in the plan: $path"
        }
    }
    $primaryConfig = Read-LocalJson $Primary.configuration ''
    $null = $primaryConfig['stryker-config'].Remove('mutate')
    $primaryCommand = Get-StrykerRecoveryCommandShape $Primary
    $breakOnFailure = $primaryConfig['stryker-config']['break-on-initial-test-failure']
    if (($breakOnFailure -isnot [bool] -or !$breakOnFailure) -and $primaryCommand -cnotmatch ' --break-on-initial-test-failure( |$)') {
        throw 'Recovery requires break-on-initial-test-failure'
    }
    $seenTargets = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($recovery in $Recoveries) {
        foreach ($field in 'runner','coverageAnalysis','productionRoot','testBoundary','toolVersion','parallelism') {
            if ($recovery[$field] -cne $Primary[$field]) { throw "Recovery changes execution configuration: $field" }
        }
        foreach ($field in 'testProjects','testSources') {
            if (Compare-Object @($Primary[$field]) @($recovery[$field]) -CaseSensitive) {
                throw "Recovery changes execution configuration: $field"
            }
        }
        $recoveryConfig = Read-LocalJson $recovery.configuration ''
        $selection = $recoveryConfig['stryker-config'].mutate
        if ($selection -isnot [System.Collections.IList] -or !$selection.Count -or
            @($selection | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_) }).Count) {
            throw 'Recovery requires an explicit targeted mutation selection'
        }
        Assert-Unique $selection 'recovery mutation selection pattern'
        $null = $recoveryConfig['stryker-config'].Remove('mutate')
        if (!(Test-OrdinalValueEqual $primaryConfig $recoveryConfig) -or
            (Get-StrykerRecoveryCommandShape $recovery) -cne $primaryCommand) {
            throw "Recovery changes execution configuration: $($recovery.id)"
        }
        foreach ($identity in $recovery.candidateIdentities) {
            if (!$seenTargets.Add($identity)) { throw "Duplicate planned recovery candidate: $identity" }
        }
    }
}

function Join-StrykerRecovery($Rows, $PrimaryRun, [System.Collections.IDictionary]$Evidence, [string]$PrimaryReportPath, [string]$PrimaryExecutionPath) {
    if ($PrimaryRun.execution.status -cnotin @('passed','pending') -or $PrimaryRun.execution.blockers.Count) {
        throw 'Primary execution evidence contains an unresolved blocker'
    }
    $primaryInputs = @($PrimaryReportPath,$PrimaryExecutionPath)
    $usedPaths = @($primaryInputs) + @($PrimaryRun.logPath)
    $inventory = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($row in $Rows) { $inventory.Add($row.candidateIdentity,$row) }
    foreach ($field in 'stryker','sdk','compiler','runtime','runner') {
        if ([string]::IsNullOrWhiteSpace($PrimaryRun.execution.toolVersions[$field])) {
            throw "Recovery requires a primary execution tool version for $field"
        }
    }

    foreach ($id in $Evidence.Keys) {
        $campaign = @($plan.campaigns | Where-Object { $_.id -ceq $id -and $_.kind -ceq 'recovery' })
        if ($campaign.Count -ne 1) { throw "Unknown recovery campaign: $id" }
        $campaign = $campaign[0]
        $binding = $Evidence[$id]
        if ($binding -isnot [System.Collections.IDictionary] -or
            (Compare-Object @('reportPath','executionPath') @($binding.Keys) -CaseSensitive) -or
            [string]::IsNullOrWhiteSpace($binding.reportPath) -or [string]::IsNullOrWhiteSpace($binding.executionPath)) {
            throw "Invalid recovery evidence binding: $id"
        }
        $usedPaths += @($binding.reportPath,$binding.executionPath)
        Assert-UniqueArtifactPaths $usedPaths
        $targeted = Read-StrykerCampaign $campaign $binding.reportPath $binding.executionPath $primaryInputs -IsRecovery
        if ($targeted.blockedReason -or $targeted.elapsedSeconds -gt $campaign.budgetSeconds -or
            $targeted.execution.status -cnotin @('passed','pending') -or $targeted.execution.blockers.Count) {
            throw "Targeted Stryker execution did not complete within its budget: $id"
        }
        $usedPaths += $targeted.logPath
        Assert-UniqueArtifactPaths $usedPaths
        if (!(Test-OrdinalValueEqual $PrimaryRun.execution.toolVersions $targeted.execution.toolVersions)) {
            throw "Recovery tool versions differ from primary: $id"
        }
        if (!(Test-OrdinalValueEqual $PrimaryRun.testIdentities $targeted.testIdentities)) {
            throw "Recovery test identities differ from primary: $id"
        }

        $reported = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $reconciled = foreach ($row in $targeted.rows) {
            if ($row.candidateIdentity -cnotin $campaign.candidateIdentities) {
                if ($row.nativeStatus -cnotin @('Ignored','CompileError')) {
                    throw "Outside declared recovery selection: $id/$($row.id)"
                }
                continue
            }
            $null = $reported.Add($row.candidateIdentity)
            if (!$inventory.ContainsKey($row.candidateIdentity)) {
                throw "Recovery candidate is absent from the primary inventory: $id/$($row.id)"
            }
            $primary = $inventory[$row.candidateIdentity]
            if ($primary.file -cnotin $campaign.scope) { throw "Outside declared recovery selection: $id/$($row.id)" }
            if ($primary.nativeStatus -cnotin @('Ignored','CompileError')) {
                throw "Contradictory recovery disposition requires review: $id/$($primary.id)"
            }
            if ($row.nativeStatus -ceq 'Pending' -or $row.status -ceq 'tool-error') {
                $reason = $row['creditWithheldReason'] ?? $row['nativeStatusReason'] ?? $row.status
                throw "Targeted Stryker execution contains an incomplete candidate: $id/$($row.id). $reason"
            }

            $primary.targetedCampaign = $id
            $primary.targetedId = $row.id
            $primary.targetedStatus = $row.nativeStatus
            if ($row.Contains('nativeStatusReason')) { $primary.targetedStatusReason = $row.nativeStatusReason }
            if ($row.nativeStatus -ceq 'Killed') {
                if (!$row.killingTestIds.Count -or @($row.killingTestIds | Where-Object {
                    !$targeted.namesById.ContainsKey($_) -or
                    ($row.coveringTestIds.Count -and '*' -cnotin $row.coveringTestIds -and $_ -cnotin $row.coveringTestIds)
                }).Count) { throw "Recovery kill requires a known killing test and compatible coverage: $id/$($row.id)" }
                Assert-Unique $row.killingTestIds 'recovery killing test ID'
                $primary.killingTests = $row.killingTests
                $primary.status = 'killed'
                $primary.detectionMechanism = $row.detectionMechanism
            } elseif ($row.nativeStatus -ceq 'Survived') {
                $primary.status = 'survived'
            } elseif ($row.nativeStatus -ceq 'Timeout') {
                $primary.status = $row.status
                if ($row.Contains('detectionMechanism')) { $primary.detectionMechanism = $row.detectionMechanism }
                if ($row.Contains('creditWithheldReason')) { $primary.creditWithheldReason = $row.creditWithheldReason }
            }
            [pscustomobject]@{
                primaryId=$primary.id; targetedId=$row.id; candidateIdentity=$row.candidateIdentity
                nativeStatus=$row.nativeStatus; policyStatus=$primary.status
            }
        }
        if (@($campaign.candidateIdentities | Where-Object { !$reported.Contains($_) }).Count) {
            throw "Declared recovery candidate missing from report: $id"
        }
        [pscustomobject]@{
            campaign=$id; nativeScore=$targeted.nativeScore; elapsedSeconds=$targeted.elapsedSeconds
            reportPath=$binding.reportPath; executionPath=$binding.executionPath; logPath=$targeted.logPath
            reportSha256=(Get-Hash $ProjectRoot $binding.reportPath)
            executionSha256=(Get-Hash $ProjectRoot $binding.executionPath)
            candidates=@($reconciled)
        }
    }
}
