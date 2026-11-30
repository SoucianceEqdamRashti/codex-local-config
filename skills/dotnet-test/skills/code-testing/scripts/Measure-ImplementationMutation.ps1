#requires -Version 7.4
param(
    [Parameter(Mandatory)][hashtable[]]$Mutants,
    [ValidateRange(0,100)][double]$Threshold,
    [switch]$RequireCritical
)
$ErrorActionPreference = 'Stop'
$counted = @('killed','survived','no-coverage','timed-out','unresolved')
$excluded = @('equivalent','invalid')
$seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($mutant in $Mutants) {
    if ([string]::IsNullOrWhiteSpace($mutant.id) -or -not $seen.Add($mutant.id)) { throw 'Missing or duplicate mutant ID' }
    if ($mutant.critical -isnot [bool]) { throw "Missing critical classification for $($mutant.id)" }
    if ($mutant.status -cnotin ($counted + $excluded + 'tool-error')) { throw "Unrecognized mutant status $($mutant.status)" }
    if ($mutant.status -cin $excluded -and
        ([string]::IsNullOrWhiteSpace($mutant.reviewer) -or [string]::IsNullOrWhiteSpace($mutant.reason))) {
        throw "Unreviewed mutation exclusion $($mutant.id)"
    }
}
$denominator = @($Mutants | Where-Object { $_.status -cin $counted }).Count
$killed = @($Mutants | Where-Object { $_.status -ceq 'killed' }).Count
$missingCritical = @($Mutants | Where-Object { $_.critical -and $_.status -cne 'killed' } | ForEach-Object { $_.id })
$score = if ($denominator) { 100.0 * $killed / $denominator }
$status = if (@($Mutants | Where-Object { $_.status -ceq 'tool-error' }).Count) { 'blocked' }
elseif ($RequireCritical -and $missingCritical.Count) { 'failed' }
elseif (-not $denominator) { 'pending' }
elseif ($PSBoundParameters.ContainsKey('Threshold') -and $score -lt $Threshold) { 'failed' }
else { 'measured' }
[ordered]@{
    status = $status
    score = $score
    killed = $killed
    denominator = $denominator
    missingCritical = $missingCritical
    mutants = $Mutants
} | ConvertTo-Json -Depth 10
