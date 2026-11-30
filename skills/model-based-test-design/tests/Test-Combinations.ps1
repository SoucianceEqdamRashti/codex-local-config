#requires -Version 7.4
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/../scripts/Combinations.ps1"
$d = @{ factors = @{ A=@('0','1'); B=@('0','1'); C=@('0','1') }; forbidden=@(@{ A='1'; B='1' }) }
$s = Get-FeasibleSpace $d 2
if ($s.Rows.Count -ne 6 -or $s.Tuples.Count -ne 11) { throw 'Expected six rows and eleven pairs' }
$r = Measure-Combinations $s @(@{ A='0'; B='0'; C='0' })
if ($r.covered -ne 3 -or $r.total -ne 11) { throw 'Expected 3/11' }
if ((Measure-Combinations $s (Select-CombinationRows $s 1)).covered -ne 11) { throw 'Expected 11/11' }
if ((Get-FeasibleSpace $d 4).Tuples.Count -ne 6) { throw 'Expected full tuples' }
try { Measure-Combinations $s @(@{ A='1'; B='1'; C='0' }); throw 'Accepted invalid row' }
catch { if ($_ -notlike '*Infeasible row*') { throw } }
try {
    Get-FeasibleSpace @{factors=@{A=@('0')};forbidden=@(@{A='0'})} 2
    throw 'Accepted impossible domain'
} catch { if ($_ -notlike '*No feasible assignments*') { throw } }
try {
    Get-FeasibleSpace $d 2 7
    throw 'Ignored enumeration budget'
} catch { if ($_ -notlike '*assignment budget exceeded*') { throw } }
'Combination regressions passed'
