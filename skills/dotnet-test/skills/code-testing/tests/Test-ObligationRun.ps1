#requires -Version 7.4
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) "obligation-$([guid]::NewGuid())"
$null = New-Item -ItemType Directory $root
$trx = Join-Path $root run.trx
try {
    $fixture = Join-Path $PSScriptRoot ../templates/obligations.fixture.json
    $mapping = Get-Content -Raw $fixture | ConvertFrom-Json
    function Check($outcome, $exitCode, $expected) {
        $definitions = foreach ($row in $mapping.obligations) {
            "<UnitTest id='$($row.id)'><TestMethod className='$($row.className)' name='$($row.method)' /></UnitTest>"
        }
        $results = foreach ($row in $mapping.obligations) {
            "<UnitTestResult testId='$($row.id)' outcome='$outcome' />"
        }
        "<TestRun><TestDefinitions>$definitions</TestDefinitions><Results>$results</Results></TestRun>" | Set-Content $trx
        $result = & "$PSScriptRoot/../scripts/Measure-ObligationRun.ps1" -Mapping $fixture -Trx $trx -ExitCode $exitCode | ConvertFrom-Json
        if ($result.covered -ne $expected) { throw "Expected $expected covered, got $($result.covered)" }
    }
    Check Passed 0 $mapping.obligations.Count
    Check Failed 1 0
    Check NotExecuted 0 0
    Check Passed 1 0
    '<TestRun><TestDefinitions/><Results/></TestRun>' | Set-Content $trx
    $result = & "$PSScriptRoot/../scripts/Measure-ObligationRun.ps1" -Mapping $fixture -Trx $trx -ExitCode 0 | ConvertFrom-Json
    if ($result.covered -ne 0 -or $result.required -ne $mapping.obligations.Count) {
        throw 'Missing results must remain in the denominator'
    }
    try {
        & "$PSScriptRoot/../scripts/Measure-ObligationRun.ps1" -Mapping $fixture -Trx $trx -ExitCode 0 -RequiredIds @('OBL-MISSING') | Out-Null
        throw 'Incomplete mapping was accepted'
    } catch {
        if ($_.Exception.Message -cne 'The mapping differs from the required obligation inventory') { throw }
    }
    Write-Output 'Passed 6 obligation evidence checks'
} finally {
    Remove-Item -LiteralPath $trx -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $root
}
