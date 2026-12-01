#requires -Version 7.4
param([Parameter(Mandatory)][string]$Path)
$ErrorActionPreference = 'Stop'
$text = (Get-Content -LiteralPath $Path -Raw).Replace("`r`n","`n")
$text = [regex]::Replace($text, '\x1b\[[0-9;]*m', '')
$native = @([regex]::Matches($text, '(?ms)^@!@!@STARTMSG 2217:4 @!@!@\n(.*?)^@!@!@ENDMSG 2217 @!@!@$'))
if ($native.Count) {
    $blocks = @($native | ForEach-Object { $_.Groups[1].Value })
} else {
    $blocks = @([regex]::Matches($text, '(?m)^State [0-9]+: <[^\n]+>\n(?:(?![ \t]*\n)[^\n]+\n)+') | ForEach-Object Value)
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
    foreach ($line in ($lines | Select-Object -Skip 1)) {
        if ($line -cnotmatch '^/\\ ([A-Za-z_][A-Za-z_0-9]*) = (.+)$' -or $state.Contains($Matches[1])) {
            throw 'Unsupported multiline or duplicate TLC state value.'
        }
        $key = $Matches[1]
        $value = $Matches[2]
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
