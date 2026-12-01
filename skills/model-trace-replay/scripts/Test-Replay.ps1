#requires -Version 7.4
param([Parameter(Mandatory)][string]$ProjectRoot, [Parameter(Mandatory)][string]$Bundle, [switch]$Normalize)
. "$PSScriptRoot/../../verification-governance/scripts/Common.ps1"
$raw = Get-Content -LiteralPath $Bundle -Raw
if (-not (Test-Json -Json $raw -SchemaFile "$PSScriptRoot/../schemas/replay-bundle.schema.json")) { throw 'Invalid replay bundle' }
$b = ConvertFrom-Json -InputObject $raw -AsHashtable
$required = @($b.modelSource, $b.tracePath)
if (-not $b.illustrative) { $required += 'coverage-policy.yaml'; $null = Read-Policy $ProjectRoot }
if ($b.illustrative -ne ($b.origin -ceq 'fixture')) { throw 'Fixture provenance mismatch' }
Assert-Hashes $b.inputs $ProjectRoot $required
$traceFile = Resolve-Artifact $ProjectRoot $b.tracePath
$loop = $null
if ($b.format -ceq 'tlc-text') {
    $counterexample = & "$PSScriptRoot/Read-TlcTextTrace.ps1" -Path $traceFile
    $states = $counterexample.States
    $loop = $counterexample.LoopTo
} else {
    $trace = Get-Content -LiteralPath $traceFile -Raw | ConvertFrom-Json -AsHashtable
    if ($b.format -ceq 'quint-itf') {
        if ($trace['states'] -isnot [array] -or $trace['vars'] -isnot [array]) { throw 'Unsupported ITF structure' }
        $states = @($trace.states | ForEach-Object {
            if ($_ -isnot [Collections.IDictionary]) { throw 'Invalid ITF state' }
            $state = [System.Management.Automation.OrderedHashtable]::new()
            foreach ($key in $_.Keys) { if ($key -cne '#meta') { $state[$key] = $_[$key] } }
            $state
        })
        $loop = $trace['loop']
    } else {
        $cex = $trace['counterexample']
        if ($cex -isnot [Collections.IDictionary] -or $cex['state'] -isnot [array] -or $cex['action'] -isnot [array]) {
            throw 'Unsupported TLC JSON export'
        }
        $states = @(for ($i=0; $i -lt $cex.state.Count; $i++) {
            $entry = $cex.state[$i]
            if ($entry -isnot [array] -or $entry.Count -ne 2 -or $entry[0] -ne ($i+1) -or $entry[1] -isnot [Collections.IDictionary]) {
                throw 'Invalid numbered TLC state'
            }
            $entry[1]
        })
        foreach ($edge in $cex.action) {
            if ($edge -isnot [array] -or $edge.Count -ne 3 -or $edge[0] -isnot [array] -or $edge[2] -isnot [array]) { throw 'Invalid TLC edge' }
            $from = $edge[0][0]
            $to = $edge[2][0]
            if ($from -lt 1 -or $from -gt $states.Count -or $to -lt 1 -or $to -gt $states.Count) { throw 'TLC edge outside trace' }
            if ($to -le $from) {
                if ($null -ne $loop -or $from -ne $states.Count) { throw 'Ambiguous TLC loop' }
                $loop = $to - 1
            }
        }
    }
}
if (-not $states.Count -or ($null -ne $loop -and ($loop -isnot [long] -and $loop -isnot [int] -or $loop -lt 0 -or $loop -ge $states.Count))) {
    throw 'Invalid trace bounds'
}
if ($b.actionSequence.Count -ne $states.Count - 1) { throw 'One annotated action is required per adjacent state pair' }
$o = $b.obligation
if ($o.traceId -cne $b.traceId) { throw 'Mismatched trace ID' }
foreach ($id in $o.requirements) { if ($id -cnotin $b.requirements) { throw "Unknown requirement: $id" } }
foreach ($id in $o.properties) { if ($id -cnotin $b.properties) { throw "Unknown property: $id" } }
$actions = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
foreach ($mapping in $b.actionMappings) {
    if (-not $actions.TryAdd($mapping.action,$mapping)) { throw "Duplicate action mapping: $($mapping.action)" }
    if (($mapping.classification -ceq 'controllable') -eq ($mapping.channel -ceq 'none')) { throw 'Invalid action channel' }
}
foreach ($name in $b.actionSequence) {
    if (-not $actions.ContainsKey($name)) { throw "Unmapped trace action: $name" }
    if ($o.disposition -ceq 'replay' -and $actions[$name].classification -ceq 'unmapped') { throw "Unresolved replay action: $name" }
}
$variables = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($state in $states) { $variables.UnionWith([string[]]@($state.Keys)) }
$observables = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($mapping in $b.stateMappings) {
    if (-not $variables.Remove($mapping.variable)) { throw "Unknown or duplicate state mapping: $($mapping.variable)" }
    if (($mapping.classification -ceq 'observable') -eq ($mapping.channel -ceq 'none')) { throw 'Invalid observation channel' }
    if ($mapping.classification -ceq 'observable') { $null = $observables.Add($mapping.variable) }
}
if ($variables.Count) { throw 'Missing state mapping classifications' }
$steps = [Collections.Generic.HashSet[int]]::new()
$lastStep = 0
foreach ($group in $o.schedule) {
    $first = ($group.steps | Measure-Object -Minimum).Minimum
    if ($first -le $lastStep) { throw 'Schedule groups cross the formal transition order' }
    $lastStep = ($group.steps | Measure-Object -Maximum).Maximum
    foreach ($step in $group.steps) {
        if ($step -gt $b.actionSequence.Count -or -not $steps.Add($step)) { throw "Invalid or duplicate scheduled step: $step" }
        if ($actions[$b.actionSequence[$step-1]].classification -cne 'controllable') { throw "Cannot schedule internal or unmapped step: $step" }
    }
}
for ($step=1; $step -le $b.actionSequence.Count; $step++) {
    if ($o.disposition -ceq 'replay' -and $actions[$b.actionSequence[$step-1]].classification -ceq 'controllable' -and -not $steps.Contains($step)) {
        throw "Missing controllable step: $step"
    }
}
foreach ($assertion in $o.assertions) {
    if ($assertion.stateIndex -ge $states.Count -or -not $observables.Contains($assertion.variable) -or
        $assertion.variable -cnotin $states[$assertion.stateIndex].Keys) { throw 'Invalid assertion observation or checkpoint' }
}
if ($o.disposition -ceq 'replay' -and $null -ne $loop) { throw 'Lasso requires an explicit alternative or finite-prefix derivation' }
if ($o.disposition -cne 'replay' -and -not $o.limitations.Count) { throw 'Alternative or blocked replay needs a limitation' }
$checkpoints = @($o.assertions | ForEach-Object stateIndex)
if ($o.disposition -ceq 'replay' -and ($states.Count - 1) -notin $checkpoints) { throw 'Missing final assertion' }
if ($Normalize) {
    return @{schemaVersion=1;traceId=$b.traceId;rawSha256=$b.inputs[$b.tracePath];sourceSha256=$b.inputs[$b.modelSource];states=$states;loopTo=$loop}
}
@{status=$(if ($o.disposition -ceq 'replay') {'ready-for-test-design'} else {$o.disposition}); traceId=$b.traceId; obligation=$o; illustrative=$b.illustrative}
