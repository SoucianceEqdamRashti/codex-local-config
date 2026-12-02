#requires -Version 7.4
param([Parameter(Mandatory)][string]$Path)
$ErrorActionPreference = 'Stop'
$text = (Get-Content -LiteralPath $Path -Raw).Replace("`r`n","`n")
$text = [regex]::Replace($text, '\x1b\[[0-9;]*m', '')
$native = @([regex]::Matches($text, '(?ms)^@!@!@STARTMSG 2217:4 @!@!@\n(.*?)^@!@!@ENDMSG 2217 @!@!@$'))
$nativeStarts = [regex]::Matches($text, '(?m)^@!@!@STARTMSG 2217:4 @!@!@$')
if ($nativeStarts.Count -ne $native.Count) { throw 'Incomplete native TLC state block.' }
if ($native.Count) {
    $blocks = @($native | ForEach-Object { $_.Groups[1].Value })
} else {
    foreach ($marker in [regex]::Matches($text, '(?m)^State [0-9]+: [^\n]*$')) {
        if ($marker.Value -cnotmatch '^State [0-9]+: (?:<[^>]+>|Stuttering\s*)$') { throw 'Unsupported TLC state header.' }
    }
    $blocks = @([regex]::Matches($text, '(?m)^State [0-9]+: <[^\n]+>(?:\n|$)(?:(?![ \t]*$|State [0-9]+: |Back to state )[^\n]+(?:\n|$))*') | ForEach-Object Value)
}
if (-not $blocks.Count) { throw 'No supported TLC state blocks found.' }
$actions = [Collections.Generic.List[string]]::new()
$states = @(for ($i = 0; $i -lt $blocks.Count; $i++) {
    $lines = $blocks[$i].TrimEnd().Split("`n")
    if ($lines[0] -cnotmatch '^(?:State )?(\d+): <([^>]+)>$' -or [int]$Matches[1] -ne $i + 1) {
        throw 'Expected a single ordered TLC trace.'
    }
    $label = $Matches[2]
    if ($i -gt 0) { $actions.Add(($label -csplit ' line ',2)[0]) }
    $state = [System.Management.Automation.OrderedHashtable]::new()
    $rawValues = [System.Management.Automation.OrderedHashtable]::new()
    $key = $null
    $bare = $false
    foreach ($line in ($lines | Select-Object -Skip 1)) {
        if ($line -cmatch '^(?<prefix>/\\ )?(?<key>[A-Za-z_][A-Za-z_0-9]*) = (?<value>.+)$') {
            $key = $Matches.key
            if ($rawValues.Contains($key)) { throw "Duplicate TLC state variable: $key" }
            if ($rawValues.Count -and ($bare -or -not $Matches.prefix)) {
                throw 'Expected TLC conjunction syntax for multiple state variables.'
            }
            $bare = -not $Matches.prefix
            $rawValues[$key] = [Collections.Generic.List[string]]::new()
            $rawValues[$key].Add($Matches.value)
        } elseif ($null -ne $key -and $line -cmatch '^[ \t]+\S' -and
            $rawValues[$key][0] -cmatch '^(?:<<|[\[\{\(])') {
            $rawValues[$key].Add($line)
        } else {
            throw "Unsupported TLC state line at state $($i + 1)."
        }
    }
    foreach ($key in $rawValues.Keys) {
        $value = $rawValues[$key] -join "`n"
        if ($rawValues[$key].Count -gt 1) {
            $closing = switch ($value[0]) { '<' { '>>' } '[' { ']' } '{' { '}' } '(' { ')' } }
            if (-not $value.TrimEnd().EndsWith($closing, [StringComparison]::Ordinal)) {
                throw "Unterminated wrapped TLC value for $key at state $($i + 1)."
            }
        }
        $integer = 0L
        $state[$key] = if ($value -ceq 'TRUE') { $true } elseif ($value -ceq 'FALSE') { $false }
        elseif ([long]::TryParse($value,[ref]$integer)) { $integer }
        elseif ($value -cmatch '^"(?:[^"\\]|\\.)*"$') { ConvertFrom-Json -InputObject $value }
        else { $value }
    }
    if (-not $state.Count) { throw 'TLC state has no supported variables.' }
    $keys = @($state.Keys | Sort-Object -CaseSensitive) -join ','
    if ($i -eq 0) { $initialKeys = $keys }
    elseif ($keys -cne $initialKeys) { throw 'TLC state variables changed. Use a full-state trace.' }
    $state
})
$loops = @([regex]::Matches($text, '(?im)^(?:State )?(?:(\d+): Stuttering\s*$|Back to state (\d+)(?:\s*[:<].*)?$)'))
if ($loops.Count -gt 1) { throw 'Ambiguous TLC loop.' }
$loop = $null
if ($loops.Count -eq 1) {
    $entry = $loops[0]
    if ($entry.Groups[1].Success) {
        if ([int]$entry.Groups[1].Value -ne ($states.Count + 1)) { throw 'Unexpected stuttering index.' }
        $loop = $states.Count - 1
    } else {
        $loop = [int]$entry.Groups[2].Value - 1
        if ($loop -lt 0 -or $loop -ge $states.Count) { throw 'TLC loop target is outside the trace.' }
    }
}
[pscustomobject]@{ States=$states; ActionSymbols=@($actions); LoopTo=$loop }
