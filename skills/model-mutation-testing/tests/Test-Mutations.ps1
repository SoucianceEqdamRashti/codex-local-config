#requires -Version 7.4
param([Parameter(Mandatory)][string]$Jar)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path "$PSScriptRoot/../scripts/Invoke-ModelMutation.ps1")) { throw 'Mutation runner is missing' }
$root = Join-Path ([IO.Path]::GetTempPath()) "mutation-test-$([guid]::NewGuid())"
$null = New-Item -ItemType Directory $root
Copy-Item "$PSScriptRoot/../../tla-modeling/examples/fixture/*" $root -Recurse
Copy-Item "$PSScriptRoot/../examples/*.json" $root
Copy-Item "$PSScriptRoot/../../verification-governance/templates/coverage-policy.yaml" $root
$pin = (Get-FileHash $Jar).Hash
$runner = "$PSScriptRoot/../scripts/Invoke-ModelMutation.ps1"
$expected = @{ Auth=@('detected','surviving','invalid','unexecuted'); Updates=@('detected'); Outbox=@('detected','detected'); Delivery=@('detected') }
foreach ($name in 'Auth','Updates','Outbox','Delivery') {
    $before = (Get-FileHash "$root/$name.tla").Hash
    $report = & $runner -ProjectRoot $root -Plan "$name-mutations.json" -Output "mutation/$name" -Jar $Jar -JarSha256 $pin
    if (($report.mutations.status -join ',') -ne ($expected[$name] -join ',') -or
        (Get-FileHash "$root/$name.tla").Hash -ne $before) { throw "Unexpected mutation result for $name" }
    foreach ($mutation in $report.mutations | Where-Object status -eq detected) {
        if (-not (Test-Path -LiteralPath "$root/$($mutation.counterexample)")) { throw 'Missing counterexample' }
    }
    if ($name -eq 'Outbox') {
        $temporal = @($report.mutations | Where-Object violation -CEQ 'liveness')
        if ($temporal.Count -ne 1) { throw 'Missing temporal violation' }
        $counterexample = $temporal[0]
        $source = (Split-Path -Parent $counterexample.resultPath).Replace('\','/') + '/model/Outbox.tla'
        $trace = $counterexample.counterexample
        $bundle = @{
            schemaVersion=1; illustrative=$false; traceId='TRACE-OUTBOX-LASSO'; format='tlc-text'
            origin='mutation'; toolVersion='Pinned TLC fixture jar'; command='TLC mutation campaign'
            seed=$null; modelSource=$source; modelRevision=$counterexample.mutantHash; tracePath=$trace
            inputs=@{}; requirements=$counterexample.obligation.requirementIds; properties=$counterexample.obligation.propertyIds
            actionSequence=@('Commit')
            actionMappings=@(@{schemaVersion=1;action='Commit';classification='internal';channel='none';operation='Commit order';reason='Formal fixture action'})
            stateMappings=@(foreach ($variable in 'row','stored','sent') {
                @{schemaVersion=1;variable=$variable;classification='abstract';channel='none';observation='Formal fixture variable';reason='Requires implementation mapping'}
            })
            obligation=@{
                schemaVersion=1;id='TEST-OUTBOX-LASSO';traceId='TRACE-OUTBOX-LASSO'
                requirements=$counterexample.obligation.requirementIds;properties=$counterexample.obligation.propertyIds
                risk='high';rationale='Derive a recovery obligation from the infinite pending state.'
                arrange=@('Arrange a pending outbox row.');schedule=@();assertions=@();cleanup='Dispose fixture.'
                disposition='alternative';limitations=@('Use a bounded failure and recovery schedule to exercise the lasso.')
            }
        }
        foreach ($path in @('coverage-policy.yaml',$source,$trace)) {
            $bundle.inputs[$path] = (Get-FileHash -LiteralPath "$root/$path").Hash.ToLowerInvariant()
        }
        $bundle | ConvertTo-Json -Depth 20 | Set-Content "$root/outbox-replay.json"
        $replay = & "$PSScriptRoot/../../model-trace-replay/scripts/Test-Replay.ps1" -ProjectRoot $root -Bundle "$root/outbox-replay.json" -Normalize
        if ($replay.loopTo -ne 1 -or $replay.states[-1].sent -ne $false -or $replay.states[-1].row -ne $true) {
            throw 'Unexpected normalization of actual outbox lasso.'
        }
    }
    if (-not (Test-Json -Json (Get-Content -Raw "$root/mutation/$name/mutation-report.json") -SchemaFile "$PSScriptRoot/../schemas/mutation-report.schema.json")) {
        throw "Invalid mutation report for $name"
    }
    foreach ($path in $report.artifacts.Keys) {
        if ((Get-FileHash -LiteralPath "$root/$path").Hash.ToLowerInvariant() -cne $report.artifacts[$path]) { throw "Stale evidence: $path" }
    }
    Write-Host "$name mutations: $($report.mutations.status -join ', ')"
}
$stopped = & $runner -ProjectRoot $root -Plan Outbox-mutations.json -Output mutation/stopped -Jar "$root/missing.jar" -JarSha256 $pin
if ($stopped.obligationStatus -ne 'blocked' -or ($stopped.mutations.status -join ',') -ne 'unexecuted,unexecuted') {
    throw 'Baseline failure should stop mutation execution'
}
$criticalPlan = Get-Content -Raw "$root/Auth-mutations.json" | ConvertFrom-Json -AsHashtable
$survivor = $criticalPlan.mutations[1]
$survivor.critical = $true
$equivalent = $criticalPlan.mutations[0]
$equivalent.id = 'equivalent-membership'
$equivalent.after = 'Call == /\ key \in {"valid"}'
$equivalent.disposition = 'equivalent'
$equivalent.review = @{
    reviewer = 'fixture-author'; rationale = 'Membership in a singleton is equality to its only element.'
    evidence = 'FIXTURE.md'
}
$criticalPlan.mutations = @($survivor, $equivalent)
$criticalPlan | ConvertTo-Json -Depth 20 | Set-Content "$root/critical.json"
$critical = & $runner -ProjectRoot $root -Plan critical.json -Output mutation/critical -Jar $Jar -JarSha256 $pin
if ($critical.obligationStatus -ne 'failed' -or ($critical.mutations.status -join ',') -ne 'surviving,equivalent') {
    throw 'Critical survivor should fail the obligation despite a reviewed equivalent mutant'
}
Write-Host "Mutation tests passed. Evidence: $root"
