#requires -Version 7.4
function Get-Projections($Row, [string[]]$Names, [int]$Remaining, [int]$Start = 0, $Prefix = @()) {
    if ($Remaining -eq 0) {
        ConvertTo-Json -Compress -InputObject $Prefix
        return
    }
    for ($i = $Start; $i -le $Names.Count - $Remaining; $i++) {
        $name = $Names[$i]
        Get-Projections $Row $Names ($Remaining - 1) ($i + 1) ($Prefix + @(@($name, $Row[$name])))
    }
}

function Get-FeasibleSpace($Domain, [int]$Strength, [int]$MaxAssignments = 10000) {
    [string[]]$names = @($Domain.factors.Keys)
    [array]::Sort($names, [StringComparer]::Ordinal)
    if (-not $names.Count -or $Strength -lt 1 -or $MaxAssignments -lt 1) { throw 'Invalid domain or limit' }
    if (@($names | Sort-Object -Unique).Count -ne $names.Count) { throw 'Factor names must be distinct ignoring case' }
    $size = 1L
    foreach ($name in $names) {
        $levels = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($value in $Domain.factors[$name]) {
            if ($value -isnot [string] -or -not $levels.Add($value)) { throw "Invalid or duplicate level: $name" }
        }
        if (-not $levels.Count) { throw "Empty factor: $name" }
        $size *= $levels.Count
        if ($size -gt $MaxAssignments) { throw 'Exact enumeration assignment budget exceeded' }
    }
    foreach ($constraint in $Domain.forbidden) {
        if (-not $constraint.Count) { throw 'Empty forbidden constraint' }
        foreach ($key in $constraint.Keys) {
            if ($key -cnotin $names) { throw "Unknown factor: $key" }
            if ($constraint[$key] -isnot [string] -or $constraint[$key] -cnotin $Domain.factors[$key]) { throw "Unknown constraint level: $key" }
        }
    }
    $effective = [Math]::Min($Strength, $names.Count)
    $projectionBound = [bigint]1
    for ($i = 1; $i -le $effective; $i++) {
        $projectionBound = ($projectionBound * ($names.Count - $i + 1)) / $i
    }
    if ($projectionBound * $size -gt 1000000) { throw 'Exact enumeration projection budget exceeded' }
    $tuples = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $rows = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $orderedRows = [Collections.Generic.List[object]]::new()
    for ($index = 0; $index -lt $size; $index++) {
        $row = [ordered]@{}
        $offset = $index
        foreach ($name in $names) {
            $levels = $Domain.factors[$name]
            $row[$name] = $levels[$offset % $levels.Count]
            $offset = [int][Math]::Floor($offset / $levels.Count)
        }
        $forbidden = $false
        foreach ($constraint in $Domain.forbidden) {
            $mismatches = @($constraint.Keys | Where-Object { $row[$_] -cne $constraint[$_] })
            if (-not $mismatches.Count) { $forbidden = $true; break }
        }
        if ($forbidden) { continue }
        $key = ConvertTo-Json -Compress -InputObject @($row.Values)
        $projections = @(Get-Projections $row $names $effective)
        $tuples.UnionWith([string[]]$projections)
        $entry = @{ row=$row; tuples=$projections }
        $rows.Add($key, $entry)
        $orderedRows.Add($entry)
    }
    if (-not $rows.Count) { throw 'No feasible assignments' }
    @{ Rows=$orderedRows; ByKey=$rows; Tuples=$tuples; Names=$names; EffectiveStrength=$effective }
}

function Measure-Combinations($Space, $Rows) {
    $missing = [Collections.Generic.HashSet[string]]::new($Space.Tuples, [StringComparer]::Ordinal)
    foreach ($row in $Rows) {
        if ($row.Count -ne $Space.Names.Count -or @($Space.Names | Where-Object { $_ -cnotin $row.Keys }).Count) {
            throw 'Infeasible row: wrong factor set'
        }
        $key = ConvertTo-Json -Compress -InputObject @($Space.Names | ForEach-Object { $row[$_] })
        if (-not $Space.ByKey.ContainsKey($key)) { throw "Infeasible row: $key" }
        $missing.ExceptWith([string[]]$Space.ByKey[$key].tuples)
    }
    [string[]]$uncovered = @($missing)
    [array]::Sort($uncovered, [StringComparer]::Ordinal)
    @{ covered=$Space.Tuples.Count - $missing.Count; total=$Space.Tuples.Count; uncovered=$uncovered }
}

function Select-CombinationRows($Space, [int]$ExhaustiveLimit, $ExistingRows = @()) {
    $measurement = Measure-Combinations $Space $ExistingRows
    if ($Space.Rows.Count -le $ExhaustiveLimit) {
        $existing = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($row in $ExistingRows) {
            $key = ConvertTo-Json -Compress -InputObject @($Space.Names | ForEach-Object { $row[$_] })
            $null = $existing.Add($key)
        }
        foreach ($entry in $Space.Rows) {
            $key = ConvertTo-Json -Compress -InputObject @($entry.row.Values)
            if (-not $existing.Contains($key)) { $entry.row }
        }
        return
    }
    $remaining = [Collections.Generic.HashSet[string]]::new([string[]]$measurement.uncovered, [StringComparer]::Ordinal)
    while ($remaining.Count) {
        $best = $null
        $gain = 0
        foreach ($entry in $Space.Rows) {
            $hits = @($entry.tuples | Where-Object { $remaining.Contains($_) }).Count
            if ($hits -gt $gain) { $best = $entry; $gain = $hits }
        }
        $best.row
        $remaining.ExceptWith([string[]]$best.tuples)
    }
}
