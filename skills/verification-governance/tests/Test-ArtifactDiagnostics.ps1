#requires -Version 7.4
$ErrorActionPreference='Stop'
$scripts=Join-Path $PSScriptRoot '../scripts'
. "$scripts/Common.ps1"
$root=Join-Path ([IO.Path]::GetTempPath()) "canonical-fixture-$([guid]::NewGuid())"
$null=New-Item -ItemType Directory "$root/engineering"
Set-Content "$root/engineering/index.json" '{}'
function Reject($Action,$Code) {
    try { & $Action | Out-Null }
    catch {
        if ((Get-GovernanceDiagnostic $_).code -cne $Code) { throw }
        return
    }
    throw "Expected diagnostic $Code"
}
try {
    $known='engineering/index.json'
    $null=& "$scripts/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths $known
    Reject { & "$scripts/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths $known,'engineering\index.json' } 'ARTIFACT_PATH_NONCANONICAL'
    Reject { & "$scripts/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths $known,$known } 'ARTIFACT_IDENTITY_DUPLICATE'
    foreach ($alias in 'engineering//index.json','engineering/./index.json','engineering/../engineering/index.json','engineering/index.json.','C:/engineering/index.json','/engineering/index.json') {
        Reject { Get-Hash $root $alias } 'ARTIFACT_PATH_NONCANONICAL'
    }
    if (Test-Path -LiteralPath "$root/engineering/INDEX.json") {
        Reject { Get-Hash $root 'engineering/INDEX.json' } 'ARTIFACT_PATH_NONCANONICAL'
    } else {
        Set-Content "$root/engineering/INDEX.json" 'different bytes'
        $hashes=& "$scripts/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths $known,'engineering/INDEX.json' | ConvertFrom-Json -AsHashtable
        if ($hashes.Count -ne 2 -or $hashes[$known] -eq $hashes['engineering/INDEX.json']) { throw 'Distinct file identities collapsed' }
    }
    Reject { Get-Hash $root 'engineering/missing.json' } 'ARTIFACT_NOT_FOUND'
    foreach ($kind in 'SymbolicLink','HardLink') {
        $link = "$root/engineering/$kind.json"
        try { $null = New-Item -ItemType $kind -Path $link -Target "$root/$known" -ErrorAction Stop }
        catch { Write-Output "SKIP $kind fixture: $($_.Exception.Message)"; continue }
        Reject { Get-Hash $root "engineering/$kind.json" } 'ARTIFACT_PATH_NONCANONICAL'
        Remove-Item -LiteralPath $link -Force
    }
    if ($IsWindows) {
        $junction = "$root/linked-dir"
        $null = New-Item -ItemType Junction -Path $junction -Target "$root/engineering"
        Reject { Get-Hash $root 'linked-dir/index.json' } 'ARTIFACT_PATH_NONCANONICAL'
        Remove-Item -LiteralPath $junction -Force
    }
    Reject { Assert-UniqueJsonKeys '{"inputs":{"a":"first","a":"second"}}' } 'ARTIFACT_IDENTITY_DUPLICATE'
    Reject { Assert-Hashes ([ordered]@{$known=('0'*64)}) $root @($known) } 'EVIDENCE_STALE'
    Set-Content "$root/coverage-policy.yaml" 'version: 1'
    Reject { Read-Policy $root } 'POLICY_VERSION_UNSUPPORTED'
    $structured = pwsh -NoProfile -ExecutionPolicy Bypass -File "$scripts/Test-CoveragePolicy.ps1" -ProjectRoot $root -RequireApproved -DiagnosticJson 2> "$root/stderr.txt"
    if ($LASTEXITCODE -eq 0) { throw 'Official gate lost failure exit behavior' }
    $diagnostic = $structured | ConvertFrom-Json
    if ($diagnostic.code -cne 'POLICY_VERSION_UNSUPPORTED' -or $diagnostic.details.actualVersion -ne 1 -or
        $diagnostic.details.supportedVersions -notcontains 2) { throw 'Missing machine-readable version diagnostic' }
    $readiness = & "$scripts/Test-WorkflowReadiness.ps1" -ProjectRoot $root -Phases @('requirements') -Tools @('no-such-governance-regression-tool')
    if ($readiness.status -cne 'blocked' -or !@($readiness.findings | Where-Object id -eq 'policy-version').Count -or
        !@($readiness.findings | Where-Object id -eq 'tool/no-such-governance-regression-tool').Count) { throw 'Expected independent diagnostics' }
    Set-Content "$root/coverage-policy.yaml" 'version: 2'
    Reject { Read-Policy $root } 'POLICY_REQUIRED_SECTION_MISSING'
    Set-Content "$root/coverage-policy.yaml" 'version: [broken'
    Reject { Read-Policy $root } 'POLICY_SCHEMA_INVALID'
    Copy-Item "$PSScriptRoot/../templates/coverage-policy.yaml" "$root/coverage-policy.yaml"
    Reject { & "$scripts/Test-CoveragePolicy.ps1" -ProjectRoot $root -RequireApproved } 'POLICY_APPROVAL_REQUIRED'
    Reject { Throw-GovernanceDiagnostic 'POLICY_VERSION_UNSUPPORTED' 'Totally new wording' 'coverage-policy.yaml' } 'POLICY_VERSION_UNSUPPORTED'
    $unknown = try {throw 'unrelated'} catch {$_}
    if ($null -ne (Get-GovernanceDiagnostic $unknown)) { throw 'Unknown error misclassified' }
    'Artifact identity and policy diagnostics regressions passed.'
} finally {
    $absolute=[IO.Path]::GetFullPath($root)
    if ((Split-Path $absolute -Leaf) -notmatch '^canonical-fixture-[0-9a-f-]{36}$' -or
        (Split-Path $absolute -Parent) -ne [IO.Path]::GetTempPath().TrimEnd([IO.Path]::DirectorySeparatorChar)) { throw 'Unexpected cleanup path' }
    Remove-Item -LiteralPath $absolute -Recurse -Force
}
