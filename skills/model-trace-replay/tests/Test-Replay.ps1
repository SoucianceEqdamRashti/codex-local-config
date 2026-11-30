#requires -Version 7.4
$ErrorActionPreference = 'Stop'
$root = "$PSScriptRoot/../examples"
$validator = "$PSScriptRoot/../scripts/Test-Replay.ps1"
foreach ($case in 'authentication','optimistic-concurrency','outbox-recovery','duplicate-delivery') {
    $result = & $validator -ProjectRoot $root -Bundle "$root/$case.json"
    if ($result.status -ne 'ready-for-test-design') { throw "Invalid fixture: $case" }
}
$file = New-TemporaryFile
try {
    $bundle = Get-Content "$root/authentication.json" -Raw | ConvertFrom-Json -AsHashtable
    $bundle.actionMappings[0].classification = 'unmapped'
    $bundle.actionMappings[0].channel = 'none'
    $bundle.obligation.disposition = 'blocked'
    $bundle.obligation.schedule = @()
    $bundle.obligation.assertions = @()
    $bundle.obligation.limitations = @('Required operation has no controllable application mapping.')
    $bundle | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $file
    if ((& $validator -ProjectRoot $root -Bundle $file).status -cne 'blocked') { throw 'Expected blocked mapping' }
    foreach ($scenario in @(
        @{message='Unmapped trace action'; change={ param($b) $b.actionMappings[0].action='unknown' }},
        @{message='Stale artifact'; change={ param($b) $b.inputs[$b.tracePath]='0'*64 }},
        @{message='Duplicate action mapping'; change={ param($b) $b.actionMappings+=@($b.actionMappings[0]) }},
        @{message='transition order'; change={ param($b) $b.obligation.schedule=@($b.obligation.schedule[1],$b.obligation.schedule[0]) }},
        @{message='Invalid assertion'; change={ param($b) $b.obligation.assertions[0].stateIndex=99 }}
    )) {
        $bundle = Get-Content "$root/authentication.json" -Raw | ConvertFrom-Json -AsHashtable
        & $scenario.change $bundle
        $bundle | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $file
        try { & $validator -ProjectRoot $root -Bundle $file | Out-Null; throw 'Accepted invalid bundle' }
        catch { if ($_ -notlike "*$($scenario.message)*") { throw } }
    }
} finally { Remove-Item -LiteralPath $file }
'Replay regressions passed'
