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
 'Governance smoke tests passed'
} finally { Remove-Item -LiteralPath $root -Recurse -Force }
