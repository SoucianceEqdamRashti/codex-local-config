#requires -Version 7.4
param([Parameter(Mandatory)][string]$ProjectRoot)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path $ProjectRoot).Path
$scripts = Join-Path $PSScriptRoot '../scripts'
$result = & "$scripts/Test-WorkflowReadiness.ps1" -ProjectRoot $root -Phases @('formal','handover') -Tools @('not-a-real-workflow-executable')
if ($result.status -ne 'blocked' -or @($result.findings | Where-Object id -eq 'policy-version').Count -ne 1 -or
    @($result.findings | Where-Object id -eq 'tool/not-a-real-workflow-executable').Count -ne 1) {
    throw 'Expected one v1 policy finding and one missing executable finding.'
}
try { & "$scripts/Test-CoveragePolicy.ps1" -ProjectRoot $root -RequireApproved; throw 'Unexpected success' }
catch { if ($_.Exception.Message -notlike '*policy version 1*') { throw } }
'Readiness and canonical admission regression passed.'
