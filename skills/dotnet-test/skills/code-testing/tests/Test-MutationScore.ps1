#requires -Version 7.4
$ErrorActionPreference = 'Stop'
$scorer = "$PSScriptRoot/../scripts/Measure-ImplementationMutation.ps1"
$rows = @(
    @{ id = '1'; status = 'killed'; critical = $true },
    @{ id = '2'; status = 'survived'; critical = $false },
    @{ id = '3'; status = 'timed-out'; critical = $false },
    @{ id = '4'; status = 'equivalent'; critical = $false; reviewer = 'Reviewer'; reason = 'Same observable behavior' }
)
$result = & $scorer -Mutants $rows -Threshold 40 -RequireCritical | ConvertFrom-Json
if ($result.denominator -ne 3 -or $result.killed -ne 1 -or $result.status -ne 'failed') { throw 'Incorrect denominator or threshold' }
$rows[0].status = 'survived'
$result = & $scorer -Mutants $rows -Threshold 0 -RequireCritical | ConvertFrom-Json
if ($result.status -ne 'failed') { throw 'Lost critical gate' }
$rows[0].status = 'tool-error'
$result = & $scorer -Mutants $rows | ConvertFrom-Json
if ($result.status -ne 'blocked') { throw 'Tool failure must block' }
Write-Output 'Passed 3 mutation evidence checks'
