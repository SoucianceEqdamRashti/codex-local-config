#requires -Version 7.4

function Get-ObligationSelectorKeys($Selectors) {
    foreach ($selector in $Selectors) {
        $parts = @($selector.className, $selector.method, $selector['assembly'], $selector['displayName'], $selector['source'])
        if (@($parts | Where-Object { $null -ne $_ -and [string]::IsNullOrWhiteSpace($_) }).Count) {
            throw 'Blank executable selector component'
        }
        if ($selector['assembly'] -and $selector['assembly'] -match '[/\\:]') {
            throw 'Executable assembly identity must be a file name'
        }
        ConvertTo-Json -InputObject $parts -Compress
    }
}

function Assert-ObligationSelectorDisjointness($Selectors) {
    $keys = @(Get-ObligationSelectorKeys $Selectors)
    if (@($keys | Sort-Object -CaseSensitive -Unique).Count -ne $keys.Count) {
        throw 'Duplicate executable selector'
    }
    for ($i=0; $i -lt $Selectors.Count; $i++) {
        $first = $Selectors[$i]
        for ($j=$i+1; $j -lt $Selectors.Count; $j++) {
            $second = $Selectors[$j]
            if ($first.className -cne $second.className -or $first.method -cne $second.method) { continue }
            if ($first['assembly'] -and $second['assembly'] -and $first['assembly'] -cne $second['assembly']) { continue }
            if ($first['displayName'] -and $second['displayName'] -and $first['displayName'] -cne $second['displayName']) { continue }
            throw 'Overlapping executable selectors'
        }
    }
}

function Read-ObligationCaseInventory($Map,[string]$ProjectRoot,[string]$Plan) {
    $explicit = @($Map.obligations | Where-Object { $_.Contains('executables') })
    foreach ($row in $explicit) { Assert-ObligationSelectorDisjointness $row.executables }
    if ($Map.schemaVersion -eq 1 -or $Map.fixture -or !$Map.obligations.Count) { return }
    if (!$Plan -or !$explicit.Count) { throw 'Supply a design plan and explicitly mapped executable cases' }
    $path = $Map.caseInventory
    $raw = Get-Content -LiteralPath (Resolve-Artifact $ProjectRoot $path) -Raw
    Assert-UniqueJsonKeys $raw
    if (!(Test-Json -Json $raw -SchemaFile "$PSScriptRoot/../schemas/obligation-case-inventory.schema.json")) {
        throw 'Invalid required executable case inventory'
    }
    $inventory = ConvertFrom-Json -InputObject $raw -AsHashtable
    Assert-Hashes $inventory.inputs $ProjectRoot (@($Plan) + @($inventory.testSources))
    $sources = @($inventory.obligations.executables.source | Sort-Object -Unique -CaseSensitive)
    if (Compare-Object -ReferenceObject $inventory.testSources -DifferenceObject $sources -CaseSensitive) {
        throw 'Executable case source identities differ from the inventory test sources'
    }
    $byId = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($row in $inventory.obligations) {
        Assert-ObligationSelectorDisjointness $row.executables
        if (!$byId.TryAdd($row.id, @(Get-ObligationSelectorKeys $row.executables))) {
            throw "Duplicate inventory obligation: $($row.id)"
        }
    }
    if ($explicit.Count -ne $byId.Count) { throw 'The mapping differs from the required executable case inventory' }
    foreach ($row in $explicit) {
        $actual = @(Get-ObligationSelectorKeys $row.executables)
        if (!$byId.ContainsKey($row.id) -or
            (Compare-Object -ReferenceObject $byId[$row.id] -DifferenceObject $actual -CaseSensitive)) {
            throw "Executable cases differ from the required inventory: $($row.id)"
        }
    }
    $inventory
}
