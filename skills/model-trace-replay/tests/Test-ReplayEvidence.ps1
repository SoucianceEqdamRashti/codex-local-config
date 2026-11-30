#requires -Version 7.4
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) "replay-evidence-$([guid]::NewGuid())"
$null = New-Item -ItemType Directory -Path $root
try {
    $skills = (Resolve-Path "$PSScriptRoot/../..").Path
    $governance = "$skills/verification-governance"
    Copy-Item "$governance/templates/coverage-policy.yaml" "$root/coverage-policy.yaml"
    foreach ($name in 'authentication.json','authentication.trace.json','model-fixture.md') {
        Copy-Item "$PSScriptRoot/../examples/$name" "$root/$name"
    }
    function Get-Inputs([string[]]$Paths) {
        & "$governance/scripts/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths $Paths | ConvertFrom-Json -AsHashtable
    }
    $paths = @('coverage-policy.yaml','authentication.json','authentication.trace.json','model-fixture.md')
    $record = Get-Content "$governance/templates/verification-evidence.json" -Raw | ConvertFrom-Json -AsHashtable
    $record.inputs = Get-Inputs $paths
    $record.phase = 'implementation-replay'
    $record | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath "$root/governance.json"
    $e = Get-Content "$PSScriptRoot/../templates/replay-evidence.json" -Raw | ConvertFrom-Json -AsHashtable
    $e.inputs = Get-Inputs ($paths + 'governance.json')
    $e.traceId = 'TRACE-authentication'
    $e.obligationId = 'REPLAY-authentication'
    $e.governanceEvidence = 'governance.json'
    $e | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath "$root/evidence.json"
    $validator = "$PSScriptRoot/../scripts/Test-ReplayEvidence.ps1"
    $result = & $validator -ProjectRoot $root -BundlePath authentication.json -EvidencePath evidence.json
    if ($result.status -cne 'pending') { throw 'Expected pending execution evidence' }
    $e.status = 'passed'
    $e | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath "$root/evidence.json"
    try {
        & $validator -ProjectRoot $root -BundlePath authentication.json -EvidencePath evidence.json
        throw 'Accepted unevidenced pass'
    } catch { if ($_ -notlike '*Evidence not passed*') { throw } }
    'Replay evidence regressions passed'
} finally {
    foreach ($name in 'authentication.json','authentication.trace.json','model-fixture.md','coverage-policy.yaml','evidence.json','governance.json') {
        Remove-Item -LiteralPath "$root/$name" -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $root
}
