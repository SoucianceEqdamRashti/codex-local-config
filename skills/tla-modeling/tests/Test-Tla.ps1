#requires -Version 7.4
param([Parameter(Mandatory)][string]$Jar)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path "$PSScriptRoot/../scripts/Invoke-TlaVerification.ps1")) { throw 'Verification runner is missing' }
$root = Join-Path ([IO.Path]::GetTempPath()) "tla-test-$([guid]::NewGuid())"
$null = New-Item -ItemType Directory $root
Copy-Item "$PSScriptRoot/../examples/fixture/*" $root -Recurse
Copy-Item "$PSScriptRoot/../../verification-governance/templates/coverage-policy.yaml" $root
$runner = "$PSScriptRoot/../scripts/Invoke-TlaVerification.ps1"
$pin = (Get-FileHash $Jar).Hash
foreach ($name in 'Auth','Updates','Outbox','Delivery') {
    $result = & $runner -ProjectRoot $root -Plan "$name.json" -Output "evidence/$name" -Jar $Jar -JarSha256 $pin
    if ($result.outcome -ne 'passed' -or $result.policyStatus -ne 'pending' -or
        $result.statistics.distinct -lt 2 -or $result.deadlock -ne 'passed') { throw "Unexpected baseline result for $name" }
    if (-not (Test-Json -Json (Get-Content -Raw "$root/evidence/$name/result.json") -SchemaFile "$PSScriptRoot/../schemas/verification-result.schema.json")) {
        throw "Invalid native verification result for $name"
    }
    & "$PSScriptRoot/../../verification-governance/scripts/Test-VerificationEvidence.ps1" -ProjectRoot $root -Path "$root/evidence/$name/governance.json" | Out-Null
    Write-Host "$name baseline: $($result.statistics.distinct) distinct states"
}
$blocked = & $runner -ProjectRoot $root -Plan Auth.json -Output evidence/missing -Jar "$root/missing.jar" -JarSha256 $pin
if ($blocked.outcome -ne 'blocked') { throw 'Missing jar did not block verification' }
Add-Content -LiteralPath "$root/Outbox.cfg" -Value '    AtomicCommit'
$ambiguous = & $runner -ProjectRoot $root -Plan Outbox.json -Output evidence/ambiguous -Jar $Jar -JarSha256 $pin
if ($ambiguous.outcome -ne 'blocked' -or $ambiguous.commands.Count) { throw 'Undeclared property continuation was not blocked at configuration validation' }
Write-Host "Native verification tests passed. Evidence: $root"
