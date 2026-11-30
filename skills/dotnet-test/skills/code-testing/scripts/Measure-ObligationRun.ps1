#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$Mapping,
    [Parameter(Mandatory)][string]$Trx,
    [Parameter(Mandatory)][int]$ExitCode,
    [string[]]$RequiredIds
)
$ErrorActionPreference = 'Stop'
$json = Get-Content -LiteralPath $Mapping -Raw
if (-not (Test-Json -Json $json -SchemaFile "$PSScriptRoot/../schemas/obligation-map.schema.json")) { throw 'Invalid obligation mapping' }
$map = ConvertFrom-Json -InputObject $json -AsHashtable
if (@($map.obligations.id | Sort-Object -Unique).Count -ne $map.obligations.Count) { throw 'Duplicate obligation IDs' }
if (-not $map.fixture -and -not $RequiredIds.Count) { throw 'Supply the independently derived required obligation IDs' }
if ($RequiredIds.Count -and (Compare-Object -ReferenceObject $RequiredIds -DifferenceObject $map.obligations.id -CaseSensitive)) {
    throw 'The mapping differs from the required obligation inventory'
}
[xml]$run = Get-Content -LiteralPath $Trx -Raw
if ($run.DocumentElement.LocalName -cne 'TestRun') { throw 'Expected a TRX TestRun' }
$definitions = $run.SelectNodes('/*/*[local-name()="TestDefinitions"]/*[local-name()="UnitTest"]')
$results = $run.SelectNodes('/*/*[local-name()="Results"]/*[local-name()="UnitTestResult"]')
$rows = foreach ($obligation in $map.obligations) {
    $ids = @($definitions | Where-Object {
        ($_.TestMethod.className -csplit ',')[0] -ceq $obligation.className -and $_.TestMethod.name -ceq $obligation.method
    } | ForEach-Object { $_.id })
    $outcomes = @($ids | ForEach-Object {
        $testId = $_
        $matchesForId = @($results | Where-Object testId -CEQ $testId)
        if ($matchesForId.Count) { $matchesForId | ForEach-Object { $_.outcome } }
        else { 'Missing' }
    })
    $status = if ($outcomes -ccontains 'Failed') { 'failed' }
    elseif ($ExitCode -eq 0 -and $ids.Count -eq 1 -and $outcomes.Count -eq 1 -and
        $outcomes[0] -ceq 'Passed') { 'passed' }
    else { 'pending' }
    [ordered]@{ id = $obligation.id; requirementIds = $obligation.requirementIds
        invariantIds = $obligation.invariantIds; status = $status; testIds = $ids; outcomes = $outcomes }
}
$covered = @($rows | Where-Object { $_.status -ceq 'passed' }).Count
[ordered]@{
    schemaVersion = 1
    fixture = $map.fixture
    mappingSha256 = (Get-FileHash -LiteralPath $Mapping).Hash.ToLowerInvariant()
    trxSha256 = (Get-FileHash -LiteralPath $Trx).Hash.ToLowerInvariant()
    exitCode = $ExitCode
    covered = $covered
    required = $map.obligations.Count
    percent = 100.0 * $covered / $map.obligations.Count
    obligations = @($rows)
} | ConvertTo-Json -Depth 10
