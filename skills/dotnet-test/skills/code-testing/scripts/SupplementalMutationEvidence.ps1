#requires -Version 7.4

$script:MutationInfrastructureFailure = '(?im)\b(?:test\s*host|test\s*runner|runner)\b[^\r\n]*(?:crash(?:ed)?|abort(?:ed)?|failed to start|unavailable)|\b(?:docker|testcontainers|postgresql|database)\b[^\r\n]*(?:unavailable|connection refused|failed to connect|startup fail)|\b(?:operation|execution|run|request) (?:was )?cancell?ed\b|\b(?:OperationCanceledException|TaskCanceledException|OutOfMemoryException|SocketException|TimeoutException)\b'

function Get-TextDigest([string]$Text) {
    $bytes = [Text.UTF8Encoding]::new($false,$true).GetBytes($Text)
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
}

function Get-MutationOffset([string]$Text, $Position) {
    $newlines = [regex]::Matches($Text, '\r\n|\n|\r')
    $line = $Position.line - 1
    $column = $Position.column - 1
    if ($line -lt 0 -or $line -gt $newlines.Count) { throw 'Mutation location is outside source' }
    $start = if ($line -eq 0) { 0 } else { $newlines[$line-1].Index + $newlines[$line-1].Length }
    $end = if ($line -eq $newlines.Count) { $Text.Length } else { $newlines[$line].Index }
    if ($column -lt 0 -or $column -gt ($end - $start)) { throw 'Mutation location is outside source' }
    return $start + $column
}

function Get-NativeCandidate($Row, [string]$SourceSha256, [string]$Source) {
    $start = Get-MutationOffset $Source $Row.location.start
    $end = Get-MutationOffset $Source $Row.location.end
    if ($end -lt $start) { throw 'Reversed native mutation location' }
    [ordered]@{
        file=$Row.file
        location=[ordered]@{
            start=[ordered]@{line=$Row.location.start.line;column=$Row.location.start.column}
            end=[ordered]@{line=$Row.location.end.line;column=$Row.location.end.column}
        }
        mutator=$Row.mutator
        replacement=$Row.replacement
        original=$Source.Substring($start,$end-$start)
        sourceSha256=$SourceSha256
    }
}

function Read-ReviewedSnapshot([string]$Path, $Plan) {
    $snapshot = Read-LocalJson $Path ''
    if ($snapshot.schemaVersion -ne 1 -or $snapshot.baseRevision -cnotmatch '^(?:[a-f0-9]{40}|[a-f0-9]{64})$' -or
        $snapshot.inputs -isnot [System.Collections.IDictionary]) {
        throw 'Invalid source snapshot manifest'
    }
    $snapshotRequired = @($Plan.inputs.Keys | Where-Object { $_ -cnotin @($Path,$Plan.greenEvidence) })
    Assert-Hashes $snapshot.inputs $ProjectRoot $snapshotRequired
    foreach ($path in $snapshotRequired) {
        if ($snapshot.inputs[$path] -cne $Plan.inputs[$path]) { throw "Incompatible snapshot input: $path" }
    }
}

function Read-SupplementalTrx($Run, [string[]]$Tests, [string]$Role, [string]$MtpVersion) {
    if (!$Run.Contains('trxPath')) { throw "Missing $Role TRX evidence" }
    $path = Resolve-Artifact $ProjectRoot $Run.trxPath
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $document = [Xml.XmlDocument]::new()
    $document.XmlResolver = $null
    $reader = [Xml.XmlReader]::Create($path,$settings)
    try { $document.Load($reader) } finally { $reader.Dispose() }
    $ns = [Xml.XmlNamespaceManager]::new($document.NameTable)
    $ns.AddNamespace('t','http://microsoft.com/schemas/VisualStudio/TeamTest/2010')
    $summary = $document.SelectSingleNode('/t:TestRun/t:ResultSummary',$ns)
    if (!$summary -or $summary.GetAttribute('outcome') -cnotin @('Passed','Completed','Failed')) {
        throw "Incomplete $Role execution"
    }
    $counters = $summary.SelectSingleNode('t:Counters',$ns)
    if (!$counters -or [int]$counters.GetAttribute('total') -ne $Tests.Count -or
        [int]$counters.GetAttribute('executed') -ne $Tests.Count) { throw "Incomplete $Role test selection" }
    foreach ($field in 'error','timeout','aborted','inconclusive','notRunnable','notExecuted','disconnected','inProgress','pending') {
        if ([int]$counters.GetAttribute($field) -ne 0) { throw "Incomplete $Role execution: $field" }
    }
    if ($MtpVersion -and [int]$counters.GetAttribute('passedButRunAborted') -ne 0) {
        throw "Incomplete $Role execution: passedButRunAborted"
    }
    $defs = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    $definitions = $document.SelectNodes('/t:TestRun/t:TestDefinitions/t:UnitTest',$ns)
    $selected = $document.SelectNodes('/t:TestRun/t:Results/t:UnitTestResult',$ns)
    $assembly = $null
    $runId = $null
    foreach ($definition in $definitions) {
        $method = $definition.SelectSingleNode('t:TestMethod',$ns)
        if ($MtpVersion) {
            # xUnit's TRX IDs are local to this run. They establish report
            # consistency, while the pinned single-UID command establishes case identity.
            $runId = $document.DocumentElement.GetAttribute('id')
            $parsedId = [guid]::Empty
            if (!$method -or ![guid]::TryParseExact($runId, 'D', [ref]$parsedId) -or $parsedId -eq [guid]::Empty -or
                $method.GetAttribute('adapterTypeName') -cne "executor://$runId/xunit.v3/$MtpVersion") {
                throw "Incompatible $Role MTP reporter"
            }
            if ($definitions.Count -ne 1 -or $selected.Count -ne 1) { throw "Duplicate or missing $Role MTP selected row" }
            $entries = $document.SelectNodes('/t:TestRun/t:TestEntries/t:TestEntry',$ns)
            $id = $definition.GetAttribute('id')
            $localId = [guid]::Empty
            $execution = $definition.SelectSingleNode('t:Execution',$ns)
            $assembly = $method.GetAttribute('codeBase').Replace('\','/')
            if (![guid]::TryParseExact($id, 'D', [ref]$localId) -or $localId -eq [guid]::Empty -or !$execution -or
                $entries.Count -ne 1 -or $entries[0].GetAttribute('testId') -cne $id -or
                $execution.GetAttribute('id') -cne $selected[0].GetAttribute('executionId') -or
                $entries[0].GetAttribute('executionId') -cne $execution.GetAttribute('id') -or
                $definition.GetAttribute('name') -cne $selected[0].GetAttribute('testName') -or
                $assembly -cnotmatch '^(?:/|[A-Za-z]:/).+/[^/]+\.dll$' -or
                $definition.GetAttribute('storage').Replace('\','/') -cne $assembly) {
                throw "Inconsistent $Role MTP report identity"
            }
        } elseif (!$method -or $method.GetAttribute('adapterTypeName') -cnotmatch '^executor://xunit/') {
            throw 'Supplemental evidence requires a VSTest xUnit TRX'
        }
        if (!$defs.TryAdd($definition.GetAttribute('id'),"$($method.GetAttribute('className')).$($method.GetAttribute('name'))")) {
            throw "Duplicate $Role test definition"
        }
    }
    $results = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($result in $selected) {
        $id = $result.GetAttribute('testId')
        if (!$defs.ContainsKey($id)) { throw "Unknown $Role result identity" }
        $test = $defs[$id]
        $messageNode = $result.SelectSingleNode('t:Output/t:ErrorInfo/t:Message',$ns)
        $stackNode = $result.SelectSingleNode('t:Output/t:ErrorInfo/t:StackTrace',$ns)
        if ($test -cnotin $Tests -or !$results.TryAdd($test,[ordered]@{
            outcome=$result.GetAttribute('outcome')
            message=if ($messageNode) { $messageNode.InnerText } else { '' }
            stack=if ($stackNode) { $stackNode.InnerText } else { '' }
            assembly=$assembly
            runId=$runId
        })) { throw "Duplicate or unexpected $Role test selection: $test" }
    }
    if ($results.Count -ne $Tests.Count -or @($results.Values | Where-Object outcome -CEQ 'Failed').Count -ne [int]$counters.GetAttribute('failed') -or
        @($results.Values | Where-Object outcome -CEQ 'Passed').Count -ne [int]$counters.GetAttribute('passed')) {
        throw "Inconsistent $Role TRX results"
    }
    if ($MtpVersion) {
        $terminal = $summary.GetAttribute('outcome')
        $rowOutcome = $results[$Tests[0]].outcome
        if (($rowOutcome -ceq 'Passed' -and $terminal -cnotin @('Passed','Completed')) -or
            ($rowOutcome -ceq 'Failed' -and $terminal -cne 'Failed') -or
            $rowOutcome -cnotin @('Passed','Failed')) { throw "Incomplete $Role MTP terminal outcome" }
    }
    return ,$results
}

function Read-MtpMutationCase($Run,$Case,$Campaign,[string]$Role,[string]$Runner) {
    if ($Runner -cnotmatch '^mtp/xunit\.v3/([0-9]+\.[0-9]+\.[0-9]+)$') { throw 'Unsupported MTP reporter version pin' }
    $version = $Matches[1]
    if ($Case.testProject -cnotin $Campaign.testProjects) { throw 'MTP selected test project is outside the plan' }
    if ($Case.id -cnotmatch '^[a-f0-9]{64}$') { throw 'Invalid MTP case identity' }
    $configuration = (Read-LocalJson $Campaign.configuration '')['stryker-config']['configuration'] ?? 'Debug'
    $command = ConvertFrom-Json -InputObject $Run.command -NoEnumerate
    $expectedCommand = @('dotnet','run','--project',$Case.testProject,'--configuration',$configuration,'--no-build','--no-restore','--',
        '--filter-uid',$Case.id,'--pre-enumerate-theories','on','--report-xunit-trx','--report-xunit-trx-filename','literal.trx',
        '--results-directory','.literal-mutation-results')
    if ($command -isnot [array] -or $command.Count -ne $expectedCommand.Count) { throw "Incompatible $Role MTP selected test command" }
    for ($index=0; $index -lt $expectedCommand.Count; $index++) {
        if ($command[$index] -isnot [string] -or $command[$index] -cne $expectedCommand[$index]) {
            throw "Incompatible $Role MTP selected test command"
        }
    }
    $result = (Read-SupplementalTrx $Run @($Case.test) $Role $version)[$Case.test]
    $assemblyName = [IO.Path]::ChangeExtension($Case.testProject,'.dll')
    $separator = $assemblyName.LastIndexOf('/')
    $assemblyPath = [regex]::Escape($assemblyName.Substring(0,$separator + 1)) + 'bin/' + [regex]::Escape($configuration) +
        '/[^/]+/' + [regex]::Escape($assemblyName.Substring($separator + 1))
    $assemblyMatch = [regex]::Match($result.assembly, '^(?<root>.+)/' + $assemblyPath + '$')
    if (!$assemblyMatch.Success) {
        throw "The $Role MTP assembly is not the selected project output"
    }
    $passed = [int]($result.outcome -ceq 'Passed')
    $failed = 1 - $passed
    if ($Run.exitCode -ne (2 * $failed) -or $Run.timedOut) { throw "Incompatible $Role MTP runner exit code or timeout" }
    $log = [IO.File]::ReadAllText((Resolve-Artifact $ProjectRoot $Run.logPath)).Replace('\','/')
    $banner = '(?m)^xUnit\.net v3 Microsoft\.Testing\.Platform(?: v[0-9]+)? Runner v' + [regex]::Escape($version) + '(?:\+[a-f0-9]+)? \('
    $summary = '(?m)^Test run summary: ' + $result.outcome + '! - ' + [regex]::Escape($result.assembly) +
        ' \([^\r\n]+\)\r?\n +total: 1\r?\n +failed: ' + $failed + '\r?\n +succeeded: ' + $passed + '\r?\n +skipped: 0\r?$'
    $producedReport = '(?m)^ +-[ ]+' + [regex]::Escape($assemblyMatch.Groups['root'].Value + '/.literal-mutation-results/literal.trx') + '\r?$'
    if ([regex]::Matches($log,$banner).Count -ne 1 -or
        [regex]::Matches($log,$producedReport).Count -ne 1 -or
        [regex]::Matches($log,$summary).Count -ne 1) {
        throw "Incomplete or incompatible $Role MTP runner log"
    }
    $result.executionRoot = $assemblyMatch.Groups['root'].Value
    return $result
}

function Read-MtpMutationCases($Record,$Campaign,$NamesById,[string]$Role,$CompletedRuns) {
    $expected = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($uid in $NamesById.Keys) {
        if ($NamesById[$uid] -cin $Record.tests) { $null = $expected.Add($uid) }
    }
    $actual = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($case in $Record.testCases) {
        if (!$expected.Remove($case.id) -or $NamesById[$case.id] -cne $case.test -or !$case.Contains($Role)) {
            throw "Unknown, duplicate or missing $Role MTP case identity: $($case.id)"
        }
        $result = Read-MtpMutationCase $case[$Role] $case $Campaign $Role $Record.toolVersions.runner
        if (!$CompletedRuns.Add($result.runId)) { throw "Duplicate MTP runner report identity: $($result.runId)" }
        $result.test = $case.test
        $actual.Add($case.id,$result)
    }
    if ($expected.Count) { throw "Incomplete $Role MTP case selection against native discovery" }
    return ,$actual
}

function Assert-MtpMutationCompilation($Compilation,$CaseResults,$TestProject,$Campaign,[string]$Role) {
    $configuration = (Read-LocalJson $Campaign.configuration '')['stryker-config']['configuration'] ?? 'Debug'
    $arguments = ConvertFrom-Json -InputObject $Compilation.command -NoEnumerate
    if ($Compilation.exitCode -ne 0 -or $arguments -isnot [array] -or $arguments.Count -lt 5 -or
        $arguments[0] -cne 'dotnet' -or $arguments[1] -cne 'build' -or $arguments[2] -cne $TestProject -or
        $arguments[3] -cne '--configuration' -or $arguments[4] -cne $configuration) {
        throw "Incompatible $Role MTP build command"
    }
    $switches = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    for ($index=5; $index -lt $arguments.Count; $index++) {
        $argument = $arguments[$index]
        if ($argument -cnotin @('--no-restore','--nologo','--disable-build-servers','--source') -or !$switches.Add($argument)) {
            throw "Incompatible $Role MTP build configuration option"
        }
        if ($argument -ceq '--source') {
            $index++
            if ($index -ge $arguments.Count -or $arguments[$index] -isnot [string] -or
                [string]::IsNullOrWhiteSpace($arguments[$index]) -or $arguments[$index].StartsWith('-')) {
                throw "Incompatible $Role MTP build source"
            }
        }
    }
    if ($switches.Contains('--source') -and $switches.Contains('--no-restore')) { throw "Incompatible $Role MTP build restore options" }
    $log = [IO.File]::ReadAllText((Resolve-Artifact $ProjectRoot $Compilation.logPath)).Replace('\','/')
    if ([regex]::Matches($log,'(?m)^Build succeeded\.\r?$').Count -ne 1 -or
        [regex]::Matches($log,'(?m)^ +0 Error\(s\)\r?$').Count -ne 1) {
        throw "Incomplete $Role MTP build log"
    }
    foreach ($assembly in @($CaseResults.Values.assembly | Select-Object -Unique)) {
        if ($log -cnotmatch ('(?m)^ +[^\r\n]+ -> ' + [regex]::Escape($assembly) + '\r?$')) {
            throw "The $Role MTP build log does not identify the tested assembly"
        }
    }
}

function Read-ReviewedMutationPlan($Record,$Review,$Plan,$Row,$Case) {
    $path = $Record.reviewedExecution.planPath
    Assert-Hashes $Plan.inputs $ProjectRoot @($path)
    $evidence = Read-LocalJson $path ''
    if ($evidence.schemaVersion -ne 1 -or $evidence.candidateIdentity -cne $Row.candidateIdentity -or
        $evidence.mechanism -cne $Review.detectionMechanism -or $evidence.caseId -cne $Case.id -or
        $evidence.command -cne $Case.baseline.command -or [string]::IsNullOrWhiteSpace($evidence.applicationEntryRationale) -or
        [string]::IsNullOrWhiteSpace($evidence.conditionsPath)) {
        throw 'Reviewed execution does not match the precommitted candidate, mechanism and selected case'
    }
    Assert-Hashes $Plan.inputs $ProjectRoot @($evidence.conditionsPath)
    Assert-Hashes $Record.inputs $ProjectRoot @($path,$evidence.conditionsPath)
    $conditions = Read-LocalJson $evidence.conditionsPath ''
    if ($conditions['schemaVersion'] -ne 1 -or $conditions['environment'] -isnot [System.Collections.IDictionary] -or
        @($conditions.environment.Values | Where-Object { $_ -isnot [string] }).Count) {
        throw 'Invalid precommitted execution conditions'
    }
    return $evidence
}

function Assert-FrozenMutationProjectReference($Plan,$Record,[string]$TestProject,[string]$ProductionProject) {
    $pending = [Collections.Generic.Queue[string]]::new()
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $pending.Enqueue($TestProject)
    while ($pending.Count) {
        $relative = $pending.Dequeue()
        if (!$seen.Add($relative)) { continue }
        Assert-Hashes $Plan.inputs $ProjectRoot @($relative)
        Assert-Hashes $Record.inputs $ProjectRoot @($relative)
        $fullPath = Resolve-Artifact $ProjectRoot $relative
        $settings = [Xml.XmlReaderSettings]::new()
        $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
        $reader = [Xml.XmlReader]::Create($fullPath,$settings)
        $xml = [Xml.XmlDocument]::new()
        $xml.XmlResolver = $null
        try { $xml.Load($reader) } finally { $reader.Dispose() }
        if ($xml.DocumentElement.LocalName -cne 'Project' -or !$xml.DocumentElement.GetAttribute('Sdk')) {
            throw 'Multi-project mutation evidence requires literal SDK ProjectReference files'
        }
        foreach ($reference in $xml.SelectNodes("//*[local-name()='ProjectReference']")) {
            $include = $reference.GetAttribute('Include')
            $excludeOutput = $reference.SelectSingleNode("*[local-name()='ReferenceOutputAssembly']")
            if ($reference.ParentNode.LocalName -cne 'ItemGroup' -or
                $reference.ParentNode.ParentNode -ne $xml.DocumentElement -or
                $reference.ParentNode.HasAttribute('Condition') -or $reference.HasAttribute('Condition') -or
                ($reference.HasAttribute('ReferenceOutputAssembly') -and $reference.GetAttribute('ReferenceOutputAssembly') -ine 'true') -or
                ($excludeOutput -and ($excludeOutput.HasAttribute('Condition') -or $excludeOutput.InnerText.Trim() -ine 'true')) -or
                $include -cnotmatch '^[^$@%*?;:<>"|]+\.csproj$' -or [IO.Path]::IsPathRooted($include.Replace('\','/'))) {
                throw 'Multi-project mutation evidence requires unconditional literal ProjectReference dependencies'
            }
            $target = [IO.Path]::GetFullPath($include.Replace('\','/'),(Split-Path $fullPath -Parent))
            $dependency = [IO.Path]::GetRelativePath($ProjectRoot,$target).Replace('\','/')
            Assert-ArtifactPath $dependency
            $pending.Enqueue($dependency)
        }
    }
    if (!$seen.Contains($ProductionProject)) { throw 'Production project is outside the frozen ProjectReference closure' }
}

function Assert-ReviewedMutationModulePlan($DetectionPlan,$Plan,$Record,$Campaign,$Case,$Row) {
    $production = $DetectionPlan['productionModule']
    if ($Case.testProject -cnotin $Campaign.testProjects) { throw 'Reviewed test project is outside the campaign' }
    $testDirectory = (Split-Path $Case.testProject -Parent).Replace('\','/')
    if (!$DetectionPlan.Contains('productionModule')) {
        if ($testDirectory -cne $Campaign.productionRoot -or
            @(Get-ChildItem -LiteralPath (Split-Path (Resolve-Artifact $ProjectRoot $Case.testProject) -Parent) -Filter '*.csproj' -File).Count -ne 1) {
            throw 'Separate candidate and test projects require frozen production module evidence'
        }
        return
    }
    if ($production -isnot [System.Collections.IDictionary] -or $production.Count -ne 3 -or
        $production['project'] -cnotmatch '\.csproj$' -or $production['assemblyName'] -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$' -or
        $production['probePath'] -cnotmatch '\.dll$' -or
        (Split-Path $production.project -Parent).Replace('\','/') -cne $Campaign.productionRoot -or
        !$Row.file.StartsWith("$($Campaign.productionRoot)/",[StringComparison]::Ordinal) -or
        $production.project -ceq $Case.testProject) {
        throw 'Invalid precommitted production project, assembly or module probe'
    }
    Assert-Hashes $Plan.inputs $ProjectRoot @($production.project,$production.probePath)
    Assert-Hashes $Record.inputs $ProjectRoot @($production.project,$production.probePath)
    $companion = "$PSScriptRoot/MutationModuleProbe/bin/Release/net10.0/MutationModuleProbe.dll"
    if (!(Test-Path -LiteralPath $companion -PathType Leaf) -or
        (Get-FileHash -LiteralPath $companion -Algorithm SHA256).Hash.ToLowerInvariant() -cne $Plan.inputs[$production.probePath]) {
        throw 'Production module probe does not match the reviewed tooling companion'
    }
    Assert-FrozenMutationProjectReference $Plan $Record $Case.testProject $production.project
}

function Assert-CompiledMutationSource([string]$Assembly,[string]$Pdb,[string]$AssemblyName,[string]$Mvid,[string]$Document,[string]$SourceSha256) {
    $assemblyStream = [IO.File]::OpenRead($Assembly)
    try {
        $pe = [System.Reflection.PortableExecutable.PEReader]::new($assemblyStream)
        try {
            $metadata = [System.Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($pe)
            if ($metadata.GetString($metadata.GetAssemblyDefinition().Name) -cne $AssemblyName -or
                $metadata.GetGuid($metadata.GetModuleDefinition().Mvid).ToString('D') -cne $Mvid) {
                throw 'Archived production PE has a different assembly name or MVID'
            }
            $debugDirectory = $pe.ReadDebugDirectory()
            $codeView = @($debugDirectory | Where-Object Type -EQ 'CodeView')
            if ($codeView.Count -ne 1 -or !$codeView[0].IsPortableCodeView) {
                throw 'Archived production PE requires one portable CodeView record'
            }
            $binding = $pe.ReadCodeViewDebugDirectoryData($codeView[0])
            $checksumEntries = @($debugDirectory | Where-Object Type -EQ 'PdbChecksum')
            if ($checksumEntries.Count -ne 1) { throw 'Archived production PE requires one portable PDB checksum record' }
            $checksum = $pe.ReadPdbChecksumDebugDirectoryData($checksumEntries[0])
            if ($checksum.AlgorithmName -cne 'SHA256') { throw 'Archived production PE must bind the PDB with SHA-256' }
            $expectedPdb = [Convert]::ToHexString([System.Linq.Enumerable]::ToArray[byte]($checksum.Checksum))
            $pdbStream = [IO.File]::OpenRead($Pdb)
            try {
                $provider = [System.Reflection.Metadata.MetadataReaderProvider]::FromPortablePdbStream($pdbStream)
                try {
                    $symbols = $provider.GetMetadataReader()
                    $header = $symbols.DebugMetadataHeader
                    $identity = [System.Reflection.Metadata.BlobContentId]::new($header.Id)
                    if ($binding.Guid -ne $identity.Guid -or $codeView[0].Stamp -ne $identity.Stamp -or $binding.Age -ne 1) {
                        throw 'Portable PDB identity does not match the archived production PE'
                    }
                    $pdbBytes = [IO.File]::ReadAllBytes($Pdb)
                    if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($pdbBytes)) -cne $expectedPdb) {
                        # Deterministic Roslyn PDB checksums omit the generated 20-byte content ID.
                        [Array]::Clear($pdbBytes,$header.IdStartOffset,$header.Id.Length)
                        if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($pdbBytes)) -cne $expectedPdb) {
                            throw 'Portable PDB checksum does not match the archived production PE'
                        }
                    }
                    $documents = @(
                        foreach ($handle in $symbols.Documents) {
                            $entry = $symbols.GetDocument($handle)
                            if ($symbols.GetString($entry.Name).Replace('\','/') -ceq $Document) { $entry }
                        }
                    )
                    $sha256 = [guid]'8829d00f-11b8-4213-878b-770e8597ac16'
                    if ($documents.Count -ne 1 -or $symbols.GetGuid($documents[0].HashAlgorithm) -ne $sha256 -or
                        [Convert]::ToHexString($symbols.GetBlobBytes($documents[0].Hash)).ToLowerInvariant() -cne $SourceSha256) {
                        throw 'Portable PDB source checksum does not match the exact candidate bytes and build document path'
                    }
                } finally { $provider.Dispose() }
            } finally { $pdbStream.Dispose() }
        } finally { $pe.Dispose() }
    } finally { $assemblyStream.Dispose() }
}

function Assert-ObservedMutationModule($Attempt,$Record,$DetectionPlan,$Row,[string[]]$Lines) {
    $actual = $Attempt['productionModule']
    $planned = $DetectionPlan.productionModule
    if ($actual -isnot [System.Collections.IDictionary] -or $actual.Count -ne 6 -or
        $actual['sha256'] -cnotmatch '^[a-f0-9]{64}$' -or $actual['mvid'] -cnotmatch '^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$' -or
        $actual['builtAssembly'] -cnotmatch '^(?:/|[A-Za-z]:/).+/[^/]+\.dll$' -or
        $actual['loadedPath'] -cnotmatch '^(?:/|[A-Za-z]:/).+/[^/]+\.dll$') {
        throw 'Missing or invalid production module observation'
    }
    Assert-UniqueArtifactPaths @($actual.assemblyEvidencePath,$actual.pdbEvidencePath,$Attempt.assemblyEvidencePath)
    Assert-Hashes $Record.inputs $ProjectRoot @($actual.assemblyEvidencePath,$actual.pdbEvidencePath)
    if ($Record.inputs[$actual.assemblyEvidencePath] -cne $actual.sha256) { throw 'Archived production assembly hash differs from the module observation' }
    $caseArgs = ConvertFrom-Json -InputObject $Attempt.command -NoEnumerate
    $testDirectory = (Split-Path $caseArgs[3] -Parent).Replace('\','/')
    $testOutput = [regex]::Match($Attempt.assembly, '^(?<root>.+)/' + [regex]::Escape($testDirectory) + '/bin/' +
        [regex]::Escape($caseArgs[5]) + '/(?<tfm>[^/]+)/[^/]+\.dll$')
    if (!$testOutput.Success) { throw 'Observed test assembly is outside its isolated configured build output' }
    $buildRoot = $testOutput.Groups['root'].Value
    $tfm = $testOutput.Groups['tfm'].Value
    $productionDirectory = (Split-Path $planned.project -Parent).Replace('\','/')
    $expectedBuilt = "$buildRoot/$productionDirectory/bin/$($caseArgs[5])/$tfm/$($planned.assemblyName).dll"
    $testCopy = ($Attempt.assembly -replace '/[^/]+$','') + "/$($planned.assemblyName).dll"
    if ($actual.builtAssembly -cne $expectedBuilt -or $actual.loadedPath -cnotin @($expectedBuilt,$testCopy)) {
        throw 'Observed production module must load from its configured output or the authorized copy in the selected test output'
    }
    $compilation = if ($Attempt.role -ceq 'pristine') { $Record.pristineCompilation } else { $Record.compilation }
    $buildLog = [IO.File]::ReadAllText((Resolve-Artifact $ProjectRoot $compilation.logPath)).Replace('\','/')
    $projectName = [IO.Path]::GetFileNameWithoutExtension($planned.project)
    if ([regex]::Matches($buildLog,'(?m)^\s*' + [regex]::Escape($projectName) + ' -> ' +
        [regex]::Escape($expectedBuilt) + '\r?$').Count -ne 1) {
        throw 'Build log does not identify the observed production module'
    }
    $entryLine = [array]::IndexOf($Lines,$DetectionPlan.entryMarker)
    $events = @(
        for ($position=0; $position -lt $Lines.Length; $position++) {
            $line = $Lines[$position]
            if ($line -ceq "MUTATION-MODULE-ERROR $($Attempt.applicationPid)") {
                throw 'Production module probe reported an error for the observed application process'
            }
            if (!$line.StartsWith('MUTATION-MODULE ',[StringComparison]::Ordinal)) { continue }
            $raw = $line.Substring('MUTATION-MODULE '.Length)
            Assert-UniqueJsonKeys $raw
            $entry = ConvertFrom-Json -InputObject $raw -AsHashtable
            if ($entry['pid'] -eq $Attempt.applicationPid -and $entry['assemblyName'] -ceq $planned.assemblyName) {
                if ($entryLine -lt 0 -or $position -ge $entryLine) {
                    throw 'Production module load must precede application entry'
                }
                $entry
            }
        }
    )
    if ($events.Count -ne 1 -or $events[0].Count -ne 5 -or $events[0]['pid'] -isnot [long] -or
        $events[0]['path'] -isnot [string] -or $events[0].path.Replace('\','/') -cne $actual.loadedPath -or
        $events[0]['sha256'] -cne $actual.sha256 -or $events[0]['mvid'] -cne $actual.mvid) {
        throw 'Expected exactly one matching host production module load event with the observed path, hash and MVID'
    }
    $sourceHash = if ($Attempt.role -ceq 'pristine') { $Row.candidate.sourceSha256 } else { $Record.mutatedSourceSha256 }
    Assert-CompiledMutationSource (Resolve-Artifact $ProjectRoot $actual.assemblyEvidencePath) (Resolve-Artifact $ProjectRoot $actual.pdbEvidencePath) $planned.assemblyName $actual.mvid "$buildRoot/$($Row.file)" $sourceHash
}

function Read-ReviewedMutationAttempts($Record,$DetectionPlan,$Case,$Baseline,$Row,[int]$ExpectedAttempts) {
    if ($DetectionPlan['timeoutMs'] -isnot [long] -or $DetectionPlan.timeoutMs -lt 1 -or
        $DetectionPlan.timeoutMs -gt 3600000 -or
        [string]::IsNullOrWhiteSpace($DetectionPlan['timeoutRationale']) -or
        [string]::IsNullOrWhiteSpace($DetectionPlan['entryMarker']) -or
        [string]::IsNullOrWhiteSpace($DetectionPlan['completionMarker']) -or
        [string]::IsNullOrWhiteSpace($DetectionPlan['applicationPidPrefix']) -or
        $DetectionPlan.entryMarker -ceq $DetectionPlan.completionMarker -or
        $DetectionPlan.entryMarker -match '[\r\n]' -or $DetectionPlan.completionMarker -match '[\r\n]' -or
        $DetectionPlan.applicationPidPrefix -match '[\r\n]' -or $Baseline.outcome -cne 'Passed') {
        throw 'Reviewed execution requires a precommitted justified bound and a passing, compatible pristine execution'
    }
    $paths = @($Record.reviewedExecution['attemptPaths'])
    if ($paths.Count -ne $ExpectedAttempts) { throw "Reviewed execution requires $ExpectedAttempts separately supervised observations" }
    Assert-Hashes $Record.inputs $ProjectRoot $paths
    $attempts = @($paths | ForEach-Object { Read-LocalJson $_ '' })
    $conditions = Get-Hash $ProjectRoot $DetectionPlan.conditionsPath
    Assert-UniqueArtifactPaths (@($paths) + @($attempts.logPath))
    Assert-Unique @($attempts.attemptId) 'supervised execution identity'
    Assert-Hashes $Record.inputs $ProjectRoot (@($attempts.logPath) + @($attempts.assemblyEvidencePath))
    Assert-Unique @($attempts | ForEach-Object { [string]$_['applicationPid'] }) 'application process identity'
    Assert-Unique @($attempts | ForEach-Object { $Record.inputs[$_.logPath] }) 'supervised log content'
    $separateModule = $DetectionPlan.Contains('productionModule')
    for ($index=0; $index -lt $attempts.Count; $index++) {
        $attempt = $attempts[$index]
        if ($attempt.schemaVersion -ne 1 -or $attempt.attemptId -cnotmatch '^[a-f0-9]{32}$' -or
            $attempt.candidateIdentity -cne $Row.candidateIdentity -or $attempt.caseId -cne $Case.id -or
            $attempt.command -cne $DetectionPlan.command -or $attempt.conditionsSha256 -cne $conditions -or
            $attempt.boundMs -ne $DetectionPlan.timeoutMs -or $attempt.elapsedMs -isnot [long] -or
            $attempt.elapsedMs -lt 0 -or $attempt.exitCode -isnot [long] -or $attempt.cleanup -cne 'complete' -or
            $attempt['applicationPid'] -isnot [long] -or $attempt.applicationPid -lt 1 -or
            $attempt['applicationExited'] -isnot [bool] -or !$attempt.applicationExited -or
            $attempt.assembly -cnotmatch '^(?:/|[A-Za-z]:/).+/[^/]+\.dll$' -or
            $attempt['assemblySha256'] -cnotmatch '^[a-f0-9]{64}$' -or
            $Record.inputs[$attempt.assemblyEvidencePath] -cne $attempt.assemblySha256) {
            throw 'Reviewed attempt lacks matched execution conditions, assembly or verified process cleanup'
        }
        if ($attempt.Contains('productionModule') -ne $separateModule) {
            throw 'Observed production module does not match the precommitted plan'
        }
        $log = [IO.File]::ReadAllText((Resolve-Artifact $ProjectRoot $attempt.logPath))
        $lines = $log -split '\r\n|\n|\r'
        if ($log -match $script:MutationInfrastructureFailure -or
            @($lines | Where-Object { $_ -ceq $DetectionPlan.entryMarker }).Count -ne 1 -or
            @($lines | Where-Object { $_ -ceq ($DetectionPlan.applicationPidPrefix + $attempt.applicationPid) }).Count -ne 1) {
            throw 'Reviewed attempt lacks application entry and PID or carries runner, infrastructure or cancellation evidence'
        }
        if ($separateModule) { Assert-ObservedMutationModule $attempt $Record $DetectionPlan $Row $lines }
        $completion = @($lines | Where-Object { $_ -ceq $DetectionPlan.completionMarker }).Count
        if ($index -eq 0) {
            if ($attempt.role -cne 'pristine' -or $attempt.outcome -cne 'completed' -or $attempt.exitCode -ne 0 -or
                $attempt.elapsedMs -ge $attempt.boundMs -or $attempt.logPath -cne $Case.baseline.logPath -or
                $attempt.assembly -cne $Baseline.assembly -or $completion -ne 1) {
                throw 'Supervised pristine execution must finish successfully within the same bound'
            }
        } else {
            $sameBinary = if ($separateModule) { $attempt.productionModule.sha256 -ceq $attempts[0].productionModule.sha256 }
                else { $attempt.assemblySha256 -ceq $attempts[0].assemblySha256 }
            $unexpectedCompletion = if ($DetectionPlan.mechanism -ceq 'assertion-failure') { $completion -gt 1 } else { $completion -ne 0 }
            if ($attempt.role -cne 'mutant' -or $attempt.assembly -ceq $Baseline.assembly -or
                $sameBinary -or $unexpectedCompletion) {
                throw 'Reviewed mutant observation requires distinct compiled bytes and mechanism-compatible application completion'
            }
        }
        $attempt
    }
}

function Assert-ReviewedMutationTimeout($Record,$DetectionPlan,$Case,$Baseline,$Row) {
    if ($Case.Contains('mutant')) { throw 'Contradictory completed result on a reviewed mutant deadline' }
    $attempts = @(Read-ReviewedMutationAttempts $Record $DetectionPlan $Case $Baseline $Row 3)
    foreach ($attempt in $attempts[1..2]) {
        $log = [IO.File]::ReadAllText((Resolve-Artifact $ProjectRoot $attempt.logPath))
        if ($attempt.outcome -cne 'deadline' -or $attempt.exitCode -eq 0 -or $attempt.elapsedMs -lt $attempt.boundMs -or
            $attempt.assembly -cne $attempts[1].assembly -or $attempt.assemblySha256 -cne $attempts[1].assemblySha256 -or
            $log -match '(?im)^Test run summary:') {
            throw 'Mutant deadline was not reproduced in the same compiled test assembly'
        }
        if ($DetectionPlan.Contains('productionModule') -and
            ($attempt.productionModule.sha256 -cne $attempts[1].productionModule.sha256 -or
                $attempt.productionModule.mvid -cne $attempts[1].productionModule.mvid)) {
            throw 'Mutant deadline was not reproduced in the same compiled production module'
        }
    }
    if ($DetectionPlan.mechanism -ceq 'nontermination') {
        if ([string]::IsNullOrWhiteSpace($DetectionPlan['progressEvidencePath'])) {
            throw 'Nontermination requires a reviewed deterministic progress argument for the same candidate and case'
        }
        Assert-Hashes $Record.inputs $ProjectRoot @($DetectionPlan.progressEvidencePath)
        $progress = Read-LocalJson $DetectionPlan.progressEvidencePath ''
        if ($progress.schemaVersion -ne 1 -or $progress.candidateIdentity -cne $Row.candidateIdentity -or
            $progress.caseId -cne $Case.id -or [string]::IsNullOrWhiteSpace($progress.analysis)) {
            throw 'Nontermination requires a reviewed deterministic progress argument for the same candidate and case'
        }
    }
    return $attempts[1].assembly
}

function Assert-ReviewedMutationException($DetectionPlan,$Failure,$Row,$Case) {
    $message = $Failure.message
    $stack = $Failure.stack -replace '\\','/'
    if ($Failure.outcome -cne 'Failed' -or $Failure.test -cne $Case.test -or
        $DetectionPlan['exceptionType'] -cnotmatch '^(?:[A-Za-z_][\w]*\.)+[A-Za-z_][\w]*Exception$' -or
        $DetectionPlan['applicationFrame'] -cnotmatch '^(?:[A-Za-z_][\w]*\.)+[A-Za-z_][\w]*$' -or
        $message -cnotmatch ('^' + [regex]::Escape($DetectionPlan.exceptionType) + '\s*:') -or
        "$message`n$stack" -match $script:MutationInfrastructureFailure) {
        throw 'Supplemental exception is not an attributable application failure'
    }
    $firstFrame = @($stack -split '\r\n|\n|\r' | Where-Object { $_ -cmatch '^\s*at ' } | Select-Object -First 1)
    $frame = '^\s*at ' + [regex]::Escape($DetectionPlan.applicationFrame) + '\([^\r\n]*\) in (?:[^\r\n]*/)?' +
        [regex]::Escape($Row.file) + ':line (?<line>[0-9]+)\s*$'
    if ($firstFrame.Count -ne 1 -or $firstFrame[0] -cnotmatch $frame -or
        [int]$Matches.line -lt $Row.candidate.location.start.line -or [int]$Matches.line -gt $Row.candidate.location.end.line) {
        throw 'Supplemental exception requires an originating frame in the exact mutated source span'
    }
}

function Set-SupplementalDisposition($Row,$Review,$Plan,$Campaign,$NativeExecution,$NamesById,[string]$SnapshotPath,[bool]$AllowReviewedDetection) {
    if ($Row.nativeStatus -cnotin @('Survived','NoCoverage','CompileError','Ignored','Timeout')) {
        throw "Conflicting disposition for native result $($Row.nativeStatus): $($Row.id)"
    }
    $record = Read-LocalJson $Review.evidencePath 'supplemental-mutation-run'
    $mtp = $record.schemaVersion -eq 2
    $mechanism = $Review['detectionMechanism']
    if ($mechanism -and (!$AllowReviewedDetection -or !$mtp -or $record.testCases.Count -ne 1 -or
        !$record.Contains('reviewedExecution') -or $Review.status -cne 'killed')) {
        throw 'Reviewed application failures and timeouts require approved policy and one frozen MTP case'
    }
    if (!$mechanism -and $record.Contains('reviewedExecution')) { throw 'Execution carries an unreviewed detection mechanism' }
    $requiredRunner = if ($mtp) { 'mtp' } else { 'vstest' }
    if ($Campaign.runner -cne $requiredRunner) { throw "Supplemental disposition requires a matching native $requiredRunner campaign" }
    $candidate = $record.candidate
    $expected = $Row.candidate
    foreach ($field in 'file','sourceSha256','mutator','replacement','original') {
        if ($candidate[$field] -cne $expected[$field]) { throw "Supplemental candidate identity differs: $($Row.id)/$field" }
    }
    foreach ($endpoint in 'start','end') {
        foreach ($coordinate in 'line','column') {
            if ($candidate.location[$endpoint][$coordinate] -ne $expected.location[$endpoint][$coordinate]) {
                throw "Supplemental candidate identity differs: $($Row.id)/$endpoint.$coordinate"
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($Review.reviewer) -or [string]::IsNullOrWhiteSpace($Review.reason) -or
        [string]::IsNullOrWhiteSpace($record.producer) -or
        $Review.reviewer.Trim() -ieq $record.producer.Trim() -or $Review.reviewer.Trim() -ieq $NativeExecution.producer.Trim()) {
        throw "Supplemental disposition requires independent review: $($Row.id)"
    }

    $phases = @($record.compilation)
    $mutatedArtifacts = @()
    if ($mtp) {
        $projects = @($record.testCases.testProject | Select-Object -Unique)
        if ($projects.Count -ne 1) { throw 'MTP literal evidence requires one independently built test project per candidate' }
        if ($record.pristineCompilation.command -cne $record.compilation.command) {
            throw 'MTP pristine and mutant compilation commands differ'
        }
        $phases += $record.pristineCompilation
        $mutatedArtifacts += $record.mutatedSourcePath
        foreach ($case in $record.testCases) {
            $phases += $case.baseline
            if ($case.Contains('mutant')) { $phases += $case.mutant }
        }
    } else {
        $phases += $record.baseline
        if ($record.Contains('mutant')) { $phases += $record.mutant }
    }
    $logs = @($phases | ForEach-Object logPath)
    $results = @($phases | Where-Object { $_.Contains('trxPath') } | ForEach-Object trxPath)
    Assert-UniqueArtifactPaths (@($logs)+@($results)+$mutatedArtifacts)
    $snapshotInputs = @($Plan.inputs.Keys | Where-Object { $_ -cne $Plan.greenEvidence })
    Assert-Hashes $record.inputs $ProjectRoot (@($snapshotInputs)+@($SnapshotPath)+@($logs)+@($results)+$mutatedArtifacts)
    foreach ($tool in 'compiler','runtime','runner') {
        if (!$NativeExecution.toolVersions.Contains($tool) -or $record.toolVersions[$tool] -cne $NativeExecution.toolVersions[$tool]) {
            throw "Supplemental execution tool version differs from the native campaign: $tool"
        }
    }
    Assert-Unique $record.tests 'supplemental test'
    foreach ($test in $record.tests) {
        if ($test -cnotin $NamesById.Values) { throw "Supplemental test is outside native test selection: $test" }
    }
    $originalSource = [Text.UTF8Encoding]::new($false,$true).GetString(
        [IO.File]::ReadAllBytes((Resolve-Artifact $ProjectRoot $expected.file)))
    $bom = if ($originalSource.StartsWith([string][char]0xfeff,[StringComparison]::Ordinal)) { 1 } else { 0 }
    $source = $originalSource.Substring($bom)
    $start = $bom + (Get-MutationOffset $source $expected.location.start)
    $end = $bom + (Get-MutationOffset $source $expected.location.end)
    $newSource = $originalSource.Substring(0,$start) + $expected.replacement + $originalSource.Substring($end)
    if ($record.mutatedSourceSha256 -cne (Get-TextDigest $newSource) -or $record.mutatedSourceSha256 -ceq $expected.sourceSha256) {
        throw "Mutated source snapshot does not match the candidate: $($Row.id)"
    }
    if ($mtp -and $record.inputs[$record.mutatedSourcePath] -cne $record.mutatedSourceSha256) {
        throw "Archived MTP transformed source does not match the candidate: $($Row.id)"
    }

    $Row.supplementalEvidencePath = $Review.evidencePath
    $Row.reviewer = $Review.reviewer
    $Row.reason = $Review.reason
    if ($Review.status -ceq 'unresolved') {
        $Row.status = if (@($phases | Where-Object timedOut).Count) {'timed-out'}
            elseif (@($phases | Where-Object { $_.exitCode -lt 0 }).Count) {'tool-error'} else {'unresolved'}
        return
    }
    if (@($phases | Where-Object timedOut).Count) { throw "Supplemental execution timed out: $($Row.id)" }
    $completedRuns = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $baseline = if ($mtp) {
        $cases = Read-MtpMutationCases $record $Campaign $NamesById 'baseline' $completedRuns
        Assert-MtpMutationCompilation $record.pristineCompilation $cases $projects[0] $Campaign 'pristine'
        ,$cases
    } else {
        if ($record.baseline.exitCode -ne 0) { throw 'Supplemental pristine execution did not pass' }
        Read-SupplementalTrx $record.baseline $record.tests 'pristine'
    }
    if (@($baseline.Values | Where-Object outcome -CNE 'Passed').Count) { throw 'Supplemental pristine test did not pass' }
    if ($Review.status -ceq 'invalid') {
        if ($record.compilation.exitCode -ne 1 -or $record.Contains('mutant') -or
            ($mtp -and @($record.testCases | Where-Object { $_.Contains('mutant') }).Count)) {
            throw 'An independently compiled candidate cannot be classified compiler-invalid'
        }
        $log = [IO.File]::ReadAllText((Resolve-Artifact $ProjectRoot $record.compilation.logPath)).Replace('\','/')
        $errors = @([regex]::Matches($log,'(?im)^[^\r\n]*\berror[\t ]+[A-Z]+[0-9]+[\t ]*:') | ForEach-Object Value)
        $sourceError = '(?:^|/)' + [regex]::Escape($Row.file) + '\([0-9]+(?:,[0-9]+)?\):[\t ]*error[\t ]+CS[0-9]{4}[\t ]*:'
        if (!$errors.Count -or @($errors | Where-Object { $_ -cnotmatch $sourceError }).Count) {
            throw 'Compiler-invalid classification requires attributable Roslyn diagnostics on the transformed source'
        }
        $Row.status = 'invalid'
        return
    }
    if ($record.compilation.exitCode -ne 0) { throw 'Incompatible supplemental mutant execution' }
    if ($mechanism) {
        $case = $record.testCases[0]
        $detectionPlan = Read-ReviewedMutationPlan $record $Review $Plan $Row $case
        Assert-ReviewedMutationModulePlan $detectionPlan $Plan $record $Campaign $case $Row
        if ($mechanism -cin @('attributed-timeout','nontermination')) {
            $assembly = Assert-ReviewedMutationTimeout $record $detectionPlan $case $baseline[$case.id] $Row
            $configuration = (Read-LocalJson $Campaign.configuration '')['stryker-config']['configuration'] ?? 'Debug'
            $assemblyName = [IO.Path]::ChangeExtension($case.testProject,'.dll')
            $assemblySuffix = '/' + [regex]::Escape((Split-Path $assemblyName -Parent).Replace('\','/')) + '/bin/' +
                [regex]::Escape($configuration) + '/[^/]+/' +
                [regex]::Escape((Split-Path $assemblyName -Leaf)) + '$'
            if ($assembly -cnotmatch $assemblySuffix) { throw 'Timeout assembly is not the selected MTP output' }
            Assert-MtpMutationCompilation $record.compilation @{($case.id)=@{assembly=$assembly}} $projects[0] $Campaign 'mutant'
            $sidecar = [IO.Path]::ChangeExtension($case.testProject,'.uniqueid')
            Assert-Hashes $Plan.inputs $ProjectRoot @($sidecar)
            $Row.killingTests = @($case.test)
            $Row.killingCaseIds = @($case.id)
            $Row.detectionMechanism = $mechanism
            $Row.status = 'killed'
            return
        }
        if (!$case.Contains('mutant') -or
            $case.mutant.command -cne $detectionPlan.command) {
            throw 'Reviewed execution requires one matching, completed MTP result'
        }
    }
    $mutant = if ($mtp) {
        $cases = Read-MtpMutationCases $record $Campaign $NamesById 'mutant' $completedRuns
        Assert-MtpMutationCompilation $record.compilation $cases $projects[0] $Campaign 'mutant'
        ,$cases
    } else {
        if (!$record.Contains('mutant') -or $record.baseline.command -cne $record.mutant.command) { throw 'Incompatible supplemental mutant execution' }
        Read-SupplementalTrx $record.mutant $record.tests 'mutant'
    }
    if ($mtp) {
        $roots = @(@($baseline.Values.executionRoot) + @($mutant.Values.executionRoot) | Select-Object -Unique)
        if ($roots.Count -gt 1) {
            $sidecar = [IO.Path]::ChangeExtension($projects[0],'.uniqueid')
            if (!$Plan.inputs.Contains($sidecar) -or
                [string]::IsNullOrWhiteSpace([IO.File]::ReadAllText((Resolve-Artifact $ProjectRoot $sidecar)))) {
                throw 'MTP selections across isolated roots require the frozen xUnit assembly identity sidecar'
            }
        }
    }
    $failing = @($mutant.Keys | Where-Object { $mutant[$_].outcome -ceq 'Failed' })
    if ($Review.status -ceq 'equivalent') {
        if ((!$mtp -and $record.mutant.exitCode -ne 0) -or $failing.Count -or
            @($mutant.Values | Where-Object outcome -CNE 'Passed').Count) { throw 'Conflicting equivalent disposition' }
        if ([string]::IsNullOrWhiteSpace($Review.equivalenceAnalysis.observableContract) -or
            [string]::IsNullOrWhiteSpace($Review.equivalenceAnalysis.analysis) -or
            @($Review.equivalenceAnalysis.limitations | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count) {
            throw 'Equivalent disposition requires scoped analysis and explicit limitations'
        }
        $Row.status = 'equivalent'
        $Row.equivalenceAnalysis = $Review.equivalenceAnalysis
        return
    }
    if ((!$mtp -and $record.mutant.exitCode -ne 1) -or !$failing.Count -or
        @($mutant.Values | Where-Object outcome -CNotIn @('Passed','Failed')).Count) {
        throw 'Supplemental kill requires completed failing tests'
    }
    if ($mechanism -cin @('application-exception','assertion-failure')) {
        $attempts = @(Read-ReviewedMutationAttempts $record $detectionPlan $case $baseline[$case.id] $Row 2)
        $observed = $attempts[1]
        if ($observed.outcome -cne 'completed' -or $observed.exitCode -ne 2 -or $observed.elapsedMs -ge $observed.boundMs -or
            $observed.logPath -cne $case.mutant.logPath -or $observed.assembly -cne $mutant[$case.id].assembly) {
            throw 'Reviewed execution requires matching supervised, completed mutant evidence'
        }
    }
    if ($mechanism -ceq 'application-exception') {
        Assert-ReviewedMutationException $detectionPlan $mutant[$case.id] $Row $case
        $Row.killingTests = @($case.test)
        $Row.killingCaseIds = @($case.id)
        $Row.detectionMechanism = $mechanism
        $Row.status = 'killed'
        return
    }
    $identity = if ($mtp) { 'caseId' } else { 'test' }
    if (@($Review.assertions | Where-Object { $_.Contains('caseId') -ne $mtp }).Count) {
        throw 'Reviewed assertion identities do not match the execution platform'
    }
    Assert-Unique @($Review.assertions | ForEach-Object { $_[$identity] }) 'reviewed assertion test'
    if (Compare-Object @($failing) @($Review.assertions | ForEach-Object { $_[$identity] }) -CaseSensitive) {
        throw 'Missing or conflicting attributable assertion review'
    }
    foreach ($assertion in $Review.assertions) {
        $failure = $mutant[$assertion[$identity]]
        $frame = '(?m)^\s*at ' + [regex]::Escape($assertion.test) + '\([^\r\n]*\) in (?:[^\r\n]+/)?' +
            [regex]::Escape($assertion.file) + ':line ' + $assertion.line + '\s*$'
        if (($mtp -and $failure.test -cne $assertion.test) -or $assertion.file -cnotin $Campaign.testSources -or
            $failure.message -cne $assertion.message -or $failure.message -cnotmatch '^Assert\.[A-Za-z0-9_]+\(' -or
            $failure.stack.Replace('\','/') -cnotmatch $frame -or
            $failure.message -match '(?i)test host|runner (?:crash|aborted)|docker.+(?:unavailable|connection|fail)|timed? out|timeout') {
            throw "Supplemental execution lacks an attributable assertion: $($assertion.test)"
        }
    }
    $Row.killingTests = if ($mtp) { @($failing | ForEach-Object { $mutant[$_].test } | Select-Object -Unique) } else { $failing }
    if ($mtp) { $Row.killingCaseIds = $failing }
    $Row.detectionMechanism = 'assertion-failure'
    $Row.status = 'killed'
}
