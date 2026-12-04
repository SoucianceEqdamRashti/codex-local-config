#requires -Version 7.4
param([switch]$LegacyBaseline)

$ErrorActionPreference = 'Stop'
$directory = Join-Path ([IO.Path]::GetTempPath()) "explicit-obligations-$([guid]::NewGuid())"
$null = New-Item -ItemType Directory $directory
$mapping = Join-Path $directory 'mapping.json'
$trx = Join-Path $directory 'run.trx'
$measure = "$PSScriptRoot/../scripts/Measure-ObligationRun.ps1"

function Write-Fixture($selectors) {
    $row = @{ id='OBL-THEORY'; requirementIds=@('REQ-01'); invariantIds=@() }
    if ($LegacyBaseline) {
        $row.className = 'Tests'
        $row.method = 'Theory'
    } else {
        $row.executables = @($selectors)
    }
    @{ schemaVersion=(1 + [int](!$LegacyBaseline)); fixture=$true; obligations=@($row) } |
        ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $mapping
}

function Test-Run($cases, [int]$expected, [string]$title, [int]$exitCode = 0) {
    $definitions = foreach ($case in $cases) {
        $execution = if ($case.executionId) { "<Execution id='$($case.executionId)' />" }
        "<UnitTest id='$($case.id)' name='$($case.name)' storage='tests.dll'>$execution<TestMethod className='Tests' name='$($case.method)' adapterTypeName='$($case.adapter)' /></UnitTest>"
    }
    $results = foreach ($case in $cases) {
        if ($case.outcome) {
            $name = $case.resultName ?? $case.name
            "<UnitTestResult testId='$($case.id)' executionId='$($case.resultExecutionId ?? $case.executionId)' testName='$name' outcome='$($case.outcome)' />"
        }
    }
    "<TestRun xmlns='http://microsoft.com/schemas/VisualStudio/TeamTest/2010'><TestDefinitions>$definitions</TestDefinitions><Results>$results</Results></TestRun>" | Set-Content -LiteralPath $trx
    $result = & $measure -Mapping $mapping -Trx $trx -ExitCode $exitCode | ConvertFrom-Json
    if ($result.covered -ne $expected) { throw "${title}: expected $expected covered, got $($result.covered)." }
}

try {
    $first = @{ className='Tests'; method='Theory'; displayName='Theory(first)' }
    $second = @{ className='Tests'; method='Theory'; displayName='Theory(second)' }
    $fact = @{ className='Tests'; method='Fact'; displayName='Fact' }
    $firstResult = @{ id='a'; method='Theory'; name='Theory(first)'; outcome='Passed' }
    $secondResult = @{ id='b'; method='Theory'; name='Theory(second)'; outcome='Passed' }
    $factResult = @{ id='f'; method='Fact'; name='Fact'; outcome='Passed' }
    Write-Fixture @($first,$second)
    Test-Run @($firstResult,$secondResult) 1 'Complete independently declared theory inventory'
    Test-Run @($firstResult) 0 'Missing definition'
    Test-Run @($firstResult,($secondResult + @{ resultName='Theory(replacement)' })) 0 'Substituted display name'
    foreach ($outcome in 'Failed','NotExecuted','Skipped','Aborted','Canceled','') {
        $bad = $secondResult.Clone()
        $bad.outcome = $outcome
        Test-Run @($firstResult,$bad) 0 "Missing or nonpassing result ($outcome)"
    }
    $duplicate = $secondResult.Clone()
    $duplicate.id = 'c'
    Test-Run @($firstResult,$secondResult,$duplicate) 0 'Ambiguous case display name'
    $duplicate.name = 'Theory(unexpected)'
    $duplicate.id = 'b'
    Test-Run @($firstResult,$secondResult,$duplicate) 0 'Conflicting TRX test identifier'
    Test-Run @($firstResult,$secondResult) 0 'Nonzero exit status' 1
    $mtp = 'executor://15b6542e-ba28-4ae9-a40d-3b778e203505/xunit.v3/3.2.2'
    $mtpOne = $firstResult + @{ executionId='a'; adapter=$mtp }
    $mtpTwo = $secondResult + @{ executionId='b'; adapter=$mtp }
    Test-Run @($mtpOne,$mtpTwo) 1 'MTP report shape and stable definition-to-result joins'
    Test-Run @($mtpOne,($mtpTwo + @{ resultExecutionId='other-run' })) 0 'Incompatible execution identity'
    $duplicateExecution = $mtpTwo.Clone()
    $duplicateExecution.executionId = 'a'
    Test-Run @($mtpOne,$duplicateExecution) 0 'Duplicate execution identity across two tests'
    Write-Fixture @($first)
    Test-Run @($firstResult,$secondResult) 1 'Single selected theory row in a full report'
    Write-Fixture @($first,$second,$fact)
    Test-Run @($firstResult,$secondResult,$factResult) 1 'Fact and theory combination'
    Test-Run @($firstResult,$secondResult) 0 'Missing second required method'
    Write-Fixture @($fact,@{ className='Tests'; method='Other'; displayName='Other' })
    Test-Run @($factResult,@{ id='g'; method='Other'; name='Other'; outcome='Passed' }) 1 'Multiple facts'
    @{ schemaVersion=2; fixture=$true; obligations=@(
        @{id='OBL-THEORY'; requirementIds=@('REQ-01'); invariantIds=@(); className='Tests'; method='Theory'}
    ) } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $mapping
    Test-Run @($firstResult) 0 'A filtered theory row requires an explicit case selector'
    @{ schemaVersion=2; fixture=$true; obligations=@() } | ConvertTo-Json | Set-Content -LiteralPath $mapping
    $result = & $measure -Mapping $mapping -Trx $trx -ExitCode 0 | ConvertFrom-Json
    if ($result.status -cne 'not-applicable' -or $result.required -ne 0 -or $null -ne $result.percent) {
        throw 'Empty scope must not state an executed-obligation percentage'
    }
    Write-Output 'Passed 21 explicit obligation evidence checks'
} finally {
    Remove-Item -LiteralPath $mapping,$trx -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $directory
}
