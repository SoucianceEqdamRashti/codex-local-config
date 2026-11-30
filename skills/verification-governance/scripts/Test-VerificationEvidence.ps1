#requires -Version 7.4
param([Parameter(Mandatory)][string]$ProjectRoot,[Parameter(Mandatory)][string]$Path,[string[]]$RequiredInputs=@(),[switch]$RequirePassed)
. "$PSScriptRoot/Common.ps1"
$r = Read-Record $Path 'verification-evidence.schema.json'
$p = Read-Policy $ProjectRoot
Assert-Hashes $r.inputs $ProjectRoot (@('coverage-policy.yaml') + $RequiredInputs)
$ids = @($r.gates | ForEach-Object { $_.id })
if (@($ids | Sort-Object -Unique).Count -ne $ids.Count) { throw 'Duplicate gate IDs' }
if ($RequirePassed -and $r.status -cne 'passed') { throw 'Evidence not passed' }
if ($r.status -ceq 'passed') {
    if ($p.approval.status -cne 'approved' -or $r.blockers.Count -or -not $r.commands.Count -or -not $r.gates.Count -or -not $r.toolVersions.Count) { throw 'Incomplete passing evidence' }
    if (@($r.gates | Where-Object { $_.status -cnotin @('passed','not-applicable') }).Count -or -not @($r.gates | Where-Object status -CEQ 'passed').Count) { throw 'Unpassed gates' }
    foreach ($c in $r.commands) { if ($c.exitCode -ne 0 -or -not $r.inputs.Contains($c.logPath)) { throw 'Missing successful command/log evidence' } }
}
[pscustomobject]@{ Status=$r.status; StructuralAndFreshnessChecks='passed' }
