#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$Mapping,
    [Parameter(Mandatory)][string]$Trx,
    [Parameter(Mandatory)][int]$ExitCode,
    [string[]]$RequiredIds,
    [string]$ProjectRoot,
    [string]$Plan,
    [string[]]$ReplayBundles=@(),
    [string]$ExecutionEvidence
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/ObligationCaseInventory.ps1"
$json = Get-Content -LiteralPath $Mapping -Raw
if (-not (Test-Json -Json $json -SchemaFile "$PSScriptRoot/../schemas/obligation-map.schema.json")) { throw 'Invalid obligation mapping' }
$map = ConvertFrom-Json -InputObject $json -AsHashtable
$adapterTypes = @()
$provenance = $null
if (@($map.obligations.id | Sort-Object -Unique).Count -ne $map.obligations.Count) { throw 'Duplicate obligation IDs' }
if (!$map.obligations.Count) {
    if ($RequiredIds) { throw 'The mapping differs from the required obligation inventory' }
    if (!$map.fixture) {
        if (!$ProjectRoot -or !$Plan) { throw 'Supply the project root and design plan to validate an empty local population' }
        $root = (Resolve-Path -LiteralPath $ProjectRoot).Path
        $mappingPath = [IO.Path]::GetRelativePath($root, (Resolve-Path -LiteralPath $Mapping).Path).Replace('\', '/')
        $validated = & "$PSScriptRoot/Test-ObligationMapping.ps1" -ProjectRoot $root -Plan $Plan -Mapping $mappingPath -ReplayBundles $ReplayBundles
        if ($validated.RequiredIds.Count) { throw 'The mapping differs from the required obligation inventory' }
    }
    [ordered]@{
        schemaVersion=$map.schemaVersion; fixture=$map.fixture; status='not-applicable'
        mappingSha256=(Get-FileHash -LiteralPath $Mapping).Hash.ToLowerInvariant()
        covered=0; required=0; percent=$null; obligations=@()
    } | ConvertTo-Json -Depth 10
    return
}
if ($map.schemaVersion -eq 2) {
    if (!$map.fixture) {
        if (!$ProjectRoot -or !$Plan -or !$ExecutionEvidence) {
            throw 'Supply the project root, design plan and passing execution evidence for explicit project case mappings'
        }
        $governance = "$PSScriptRoot/../../../../verification-governance/scripts"
        . "$governance/Common.ps1"
        Assert-UniqueJsonKeys $json
        $root = (Resolve-Path -LiteralPath $ProjectRoot).Path
        $mappingPath = [IO.Path]::GetRelativePath($root, (Resolve-Path -LiteralPath $Mapping).Path).Replace('\', '/')
        $trxPath = [IO.Path]::GetRelativePath($root, (Resolve-Path -LiteralPath $Trx).Path).Replace('\', '/')
        $validated = & "$PSScriptRoot/Test-ObligationMapping.ps1" -ProjectRoot $root -Plan $Plan -Mapping $mappingPath -ReplayBundles $ReplayBundles
        if ($RequiredIds -and (Compare-Object $validated.RequiredIds $RequiredIds -CaseSensitive)) {
            throw 'The supplied required obligation inventory differs from the validated design'
        }
        $RequiredIds = $validated.RequiredIds
        $inventory = Read-ObligationCaseInventory $map $root $Plan
        $adapterTypes = $inventory.adapterTypes
        $evidencePath = Resolve-Artifact $root $ExecutionEvidence
        $null = & "$governance/Test-VerificationEvidence.ps1" -ProjectRoot $root -Path $evidencePath -RequiredInputs (@($trxPath) + $inventory.testSources) -RequirePassed
        $evidence = Get-Content -LiteralPath $evidencePath -Raw | ConvertFrom-Json -AsHashtable
        if ($evidence.phase -cne 'implementation' -or
            $evidence.toolVersions['runner'] -cne $inventory.runner -or @($evidence.commands | Where-Object {
            $_.logPath -ceq $trxPath -and $_.exitCode -eq $ExitCode
        }).Count -ne 1) {
            throw 'Execution evidence does not uniquely bind the runner, TRX and command exit code'
        }
        $provenance = [ordered]@{
            plan=$Plan; planSha256=$validated.Inputs[$Plan]
            caseInventory=$map.caseInventory; caseInventorySha256=$validated.Inputs[$map.caseInventory]
            executionEvidence=$ExecutionEvidence; executionEvidenceSha256=(Get-Hash $root $ExecutionEvidence)
            runner=$inventory.runner; adapterTypes=$adapterTypes
        }
    } else {
        $null = Read-ObligationCaseInventory $map '' ''
    }
}
if (-not $map.fixture -and -not $RequiredIds.Count) { throw 'Supply the independently derived required obligation IDs' }
if ($RequiredIds.Count -and (Compare-Object -ReferenceObject $RequiredIds -DifferenceObject $map.obligations.id -CaseSensitive)) {
    throw 'The mapping differs from the required obligation inventory'
}
[xml]$run = Get-Content -LiteralPath $Trx -Raw
if ($run.DocumentElement.LocalName -cne 'TestRun') { throw 'Expected a TRX TestRun' }
$definitions = $run.SelectNodes('/*/*[local-name()="TestDefinitions"]/*[local-name()="UnitTest"]')
$results = $run.SelectNodes('/*/*[local-name()="Results"]/*[local-name()="UnitTestResult"]')
$usedTestIds = $definitions | Group-Object -Property { $_.GetAttribute('id') } -CaseSensitive -AsHashTable
$usedExecutionIds = $results | Where-Object { $_.GetAttribute('executionId') } |
    Group-Object -Property { $_.GetAttribute('executionId') } -CaseSensitive -AsHashTable
$rows = foreach ($obligation in $map.obligations) {
    $selectors = if ($obligation.Contains('executables')) { $obligation.executables }
        else { @{ className=$obligation.className; method=$obligation.method } }
    $legacyDefinitionIds = @()
    $observations = @(foreach ($selector in $selectors) {
        $displayName = $selector['displayName']
        $assembly = $selector['assembly']
        $matching = @($definitions | Where-Object {
            $method = $_.SelectSingleNode('./*[local-name()="TestMethod"]')
            if ($null -eq $method) { return $false }
            $codeBase = $method.GetAttribute('codeBase')
            $storage = if ($codeBase) { $codeBase } else { $_.GetAttribute('storage') }
            ($method.GetAttribute('className') -csplit ',')[0] -ceq $selector.className -and
                $method.GetAttribute('name') -ceq $selector.method -and
                (!$displayName -or $_.GetAttribute('name') -ceq $displayName) -and
                (!$assembly -or [IO.Path]::GetFileName($storage.Replace('\','/')) -ceq $assembly)
        })
        if ($map.schemaVersion -eq 1) {
            # Keep the original result detail and cardinality for historical method-only mappings.
            $legacyDefinitionIds = @($matching | ForEach-Object { $_.GetAttribute('id') })
            foreach ($definition in $matching) {
                $testId = $definition.GetAttribute('id')
                $historicalResults = @($results | Where-Object { $_.GetAttribute('testId') -ceq $testId })
                if (!$historicalResults.Count) { [ordered]@{ testId=$testId; outcome='Missing' } }
                else {
                    foreach ($result in $historicalResults) {
                        [ordered]@{ testId=$testId; outcome=$result.GetAttribute('outcome') }
                    }
                }
            }
            continue
        }
        if (!$matching.Count) { [ordered]@{ selector=$selector; testId=$null; outcome='Missing' }; continue }
        if ($matching.Count -ne 1) {
            foreach ($definition in $matching) {
                [ordered]@{ selector=$selector; testId=$definition.GetAttribute('id'); outcome='Ambiguous' }
            }
            continue
        }
        $definition = $matching[0]
        $testId = $definition.GetAttribute('id')
        $matchingResults = @($results | Where-Object { $_.GetAttribute('testId') -ceq $testId })
        $outcome = if (!$testId -or $usedTestIds[$testId].Count -ne 1 -or $matchingResults.Count -gt 1) { 'Ambiguous' }
        elseif ($adapterTypes.Count -and $obligation.Contains('executables') -and
            $definition.SelectSingleNode('./*[local-name()="TestMethod"]').GetAttribute('adapterTypeName') -cnotin $adapterTypes) { 'IncompatibleAdapter' }
        elseif (!$matchingResults.Count) { 'Missing' }
        else {
            $result = $matchingResults[0]
            $definitionName = $definition.GetAttribute('name')
            $execution = $definition.SelectSingleNode('./*[local-name()="Execution"]')
            $executionId = $result.GetAttribute('executionId')
            if ($executionId -and $usedExecutionIds[$executionId].Count -ne 1) { 'Ambiguous' }
            elseif (!$displayName -and $definitionName -cnotin @($selector.method, "$($selector.className).$($selector.method)")) {
                'RequiresExplicitSelector'
            }
            elseif ($result.GetAttribute('testName') -cne $definitionName) { 'IdentityMismatch' }
            elseif ($execution -and $execution.GetAttribute('id') -cne $executionId) { 'IdentityMismatch' }
            else { $result.GetAttribute('outcome') }
        }
        [ordered]@{
            selector=$selector; testId=$testId; outcome=$outcome
            executionId=if ($matchingResults.Count -eq 1) { $matchingResults[0].GetAttribute('executionId') }
        }
    })
    $ids = if ($map.schemaVersion -eq 1) { $legacyDefinitionIds }
        else { @($observations | Where-Object testId | ForEach-Object testId) }
    $ids = @($ids | Where-Object { $null -ne $_ })
    $outcomes = @($observations | ForEach-Object outcome)
    $status = if ($outcomes -ccontains 'Failed') { 'failed' }
    elseif ($ExitCode -eq 0 -and $outcomes.Count -and
        ($map.schemaVersion -eq 2 -or ($ids.Count -eq 1 -and $outcomes.Count -eq 1)) -and
        !@($outcomes | Where-Object { $_ -cne 'Passed' }).Count) { 'passed' }
    else { 'pending' }
    $row = [ordered]@{ id = $obligation.id; requirementIds = $obligation.requirementIds
        invariantIds = $obligation.invariantIds; status = $status; testIds = $ids; outcomes = $outcomes }
    if ($obligation.Contains('executables')) { $row.caseResults = $observations }
    $row
}
$covered = @($rows | Where-Object { $_.status -ceq 'passed' }).Count
$measurement = [ordered]@{
    schemaVersion = $map.schemaVersion
    fixture = $map.fixture
    mappingSha256 = (Get-FileHash -LiteralPath $Mapping).Hash.ToLowerInvariant()
    trxSha256 = (Get-FileHash -LiteralPath $Trx).Hash.ToLowerInvariant()
    exitCode = $ExitCode
    covered = $covered
    required = $map.obligations.Count
    percent = 100.0 * $covered / $map.obligations.Count
    obligations = @($rows)
}
if ($provenance) { $measurement.provenance = $provenance }
$measurement | ConvertTo-Json -Depth 10
