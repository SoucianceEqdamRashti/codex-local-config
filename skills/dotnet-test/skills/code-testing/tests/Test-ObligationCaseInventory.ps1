#requires -Version 7.4
. "$PSScriptRoot/../../../../verification-governance/scripts/Common.ps1"
. "$PSScriptRoot/../scripts/ObligationCaseInventory.ps1"

$root = Join-Path ([IO.Path]::GetTempPath()) "case-inventory-$([guid]::NewGuid())"
$null = New-Item -ItemType Directory $root
$first = @{ className='Tests'; method='Theory'; displayName='Theory(first)'; assembly='Tests.dll'; source='Test.cs' }
$second = $first.Clone()
$second.displayName = 'Theory(second)'
$row = @{ id='OBL-THEORY'; executables=@($first,$second) }
$map = @{ schemaVersion=2; fixture=$false; caseInventory='inventory.json'; obligations=@($row) }

function Assert-Rejection([scriptblock]$Action, [string]$Expected) {
    try { & $Action | Out-Null }
    catch {
        if ($_.Exception.Message -like "*$Expected*") { return }
        throw
    }
    throw "Invalid case inventory accepted. Expected: $Expected"
}

function Write-Inventory {
    $inventory | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath "$root/inventory.json"
}

try {
    Set-Content -LiteralPath "$root/plan.json" -Value '{}'
    Set-Content -LiteralPath "$root/Test.cs" -Value '[InlineData(1), InlineData(2)]'
    $inventory = @{
        schemaVersion=1
        inputs=@{'plan.json'=(Get-Hash $root 'plan.json'); 'Test.cs'=(Get-Hash $root 'Test.cs')}
        testSources=@('Test.cs')
        runner='MTP with xUnit v3'
        adapterTypes=@('executor://15b6542e-ba28-4ae9-a40d-3b778e203505/xunit.v3/3.2.2')
        obligations=@($row)
    }
    Write-Inventory
    $null = Read-ObligationCaseInventory $map $root 'plan.json'

    $map.obligations = @(@{ id=$row.id; executables=@($first) })
    Assert-Rejection { Read-ObligationCaseInventory $map $root 'plan.json' } 'Executable cases differ'

    $map.obligations = @(@{ id=$row.id; executables=@($first,$first) })
    Assert-Rejection { Read-ObligationCaseInventory $map $root 'plan.json' } 'Duplicate executable selector'

    $overlap = $first.Clone()
    $overlap.Remove('assembly')
    $map.obligations = @(@{ id=$row.id; executables=@($first,$overlap) })
    Assert-Rejection { Read-ObligationCaseInventory $map $root 'plan.json' } 'Overlapping executable selectors'

    $map.obligations = @($row)
    $inventory.obligations = @($row,$row)
    Write-Inventory
    Assert-Rejection { Read-ObligationCaseInventory $map $root 'plan.json' } 'Duplicate inventory obligation'

    $inventory.obligations = @($row)
    Write-Inventory
    Set-Content -LiteralPath "$root/Test.cs" -Value '[InlineData(1), InlineData(3)]'
    Assert-Rejection { Read-ObligationCaseInventory $map $root 'plan.json' } 'Stale artifact: Test.cs'
    Assert-Rejection { Read-ObligationCaseInventory $map $root 'other-plan.json' } 'Missing mandatory input'
    Write-Output 'Passed 7 independent executable inventory checks'
} finally {
    Remove-Item -LiteralPath "$root/plan.json","$root/Test.cs","$root/inventory.json" -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $root
}
