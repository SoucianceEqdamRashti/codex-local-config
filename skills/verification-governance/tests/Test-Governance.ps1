#requires -Version 7.4
$ErrorActionPreference='Stop'
$s=Join-Path $PSScriptRoot '../scripts'
$root=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path $root | Out-Null
function Reject([scriptblock]$Action) { $rejected=$false; try { & $Action | Out-Null } catch { $rejected=$true }; if (-not $rejected) { throw 'Expected rejection' } }
try {
 Copy-Item "$PSScriptRoot/../templates/coverage-policy.yaml" "$root/coverage-policy.yaml"
 & "$s/Test-CoveragePolicy.ps1" -ProjectRoot $root | Out-Null
 Reject { & "$s/Test-CoveragePolicy.ps1" -ProjectRoot $root -RequireApproved }
 $hashes=& "$s/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths 'coverage-policy.yaml' | ConvertFrom-Json -AsHashtable
 $record=Get-Content "$PSScriptRoot/../templates/verification-evidence.json" -Raw | ConvertFrom-Json -AsHashtable
 $record.inputs=$hashes
 $path=Join-Path $root 'report.json'
 $record | ConvertTo-Json -Depth 20 | Set-Content $path
 & "$s/Test-VerificationEvidence.ps1" -ProjectRoot $root -Path $path | Out-Null
 Reject { & "$s/Test-VerificationEvidence.ps1" -ProjectRoot $root -Path $path -RequirePassed }
 Add-Content "$root/coverage-policy.yaml" '# changed'
 Reject { & "$s/Test-VerificationEvidence.ps1" -ProjectRoot $root -Path $path }
 Reject { & "$s/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths '../outside' }
 function Get-PolicyFields($Map, [string]$Prefix) {
    foreach ($key in $Map.Keys) {
        $path = if ($Prefix) { "$Prefix.$key" } else { $key }
        if ($Map[$key] -is [Collections.IDictionary]) { Get-PolicyFields $Map[$key] $path }
        else { $path }
    }
}
$policy = ConvertFrom-Yaml -Yaml (Get-Content -LiteralPath "$PSScriptRoot/../templates/coverage-policy.yaml" -Raw) -Ordered
$expected = @(Get-PolicyFields $policy '')
$matrix = Get-Content -LiteralPath "$PSScriptRoot/../references/policy-enforcement.md" -Raw
$documented = @([regex]::Matches($matrix, '(?m)^\| `([a-zA-Z0-9.]+)` \|') | ForEach-Object { $_.Groups[1].Value })
if (Compare-Object $expected $documented -CaseSensitive) { throw 'Policy enforcement matrix differs from the canonical template.' }
"Governance smoke tests passed. Documented policy fields: $($documented.Count)."
} finally { Remove-Item -LiteralPath $root -Recurse -Force }
