#requires -Version 7.4
$ErrorActionPreference = 'Stop'
$reader = "$PSScriptRoot/../scripts/Read-TlcTextTrace.ps1"
$file = New-TemporaryFile
function Read-Trace([string]$Text) {
    [IO.File]::WriteAllText($file.FullName, $Text.Replace("`r`n", "`n"))
    & $reader -Path $file.FullName
}
try {
    $one = @'
State 1: <Initial predicate>
s = [ rows |-> << [id |-> 1,
                     name |-> "single"] >>,
      allowed |-> TRUE ]

State 2: <commit(1) line 3, col 1 of module Update>
s = [ rows |-> << [id |-> 1,
                     name |-> "double"] >>,
      allowed |-> TRUE ]
'@
    $result = Read-Trace $one
    if ($result.States.Count -ne 2 -or $result.ActionSymbols[0] -cne 'commit(1)' -or
        $result.States[0]['s'] -cnotmatch '"single"\] >>,\n      allowed \|-> TRUE \]' -or
        $result.States[1]['s'] -cnotmatch '"double"') { throw 'Wrapped single-variable states changed.' }

    $native = @'
@!@!@STARTMSG 2217:4 @!@!@
1: <Initial predicate>
/\ rows = << [id |-> 1,
             name |-> "desk"] >>
/\ ready = FALSE
/\ count = 0
@!@!@ENDMSG 2217 @!@!@
@!@!@STARTMSG 2217:4 @!@!@
2: <Insert line 3, col 1 of module Update>
/\ rows = << [id |-> 2,
             name |-> "chair"] >>
/\ ready = TRUE
/\ count = 1
@!@!@ENDMSG 2217 @!@!@
Back to state 1
'@
    $result = Read-Trace $native
    if ($result.LoopTo -ne 0 -or $result.ActionSymbols[0] -cne 'Insert' -or
        $result.States[1].ready -isnot [bool] -or -not $result.States[1].ready -or
        $result.States[1].count -isnot [long] -or $result.States[1].count -ne 1 -or
        $result.States[1].rows -cnotmatch '"chair"') { throw 'Native wrapped state or loop changed.' }

    foreach ($case in @(
        @{Text="State 1: <Initial predicate>`n/\ x = 1`n/\ x = 2"; Message='Duplicate TLC state variable'},
        @{Text="State 1: <Initial predicate>`nx = <<`nunsupported message"; Message='Unsupported TLC state line'},
        @{Text="State 1: <Initial predicate>`nx = << 1,`n      2"; Message='Unterminated wrapped TLC value'},
        @{Text="State 1: <Initial predicate>`nx = 1`nState 2: unsupported"; Message='Unsupported TLC state header'},
        @{Text="State 1: <Initial predicate>`ns = 1`nState 2: <Step>`n"; Message='TLC state has no supported variables'}
    )) {
        try {
            Read-Trace $case.Text | Out-Null
            throw 'Accepted unsupported trace.'
        } catch { if ($_ -notlike "*$($case.Message)*") { throw } }
    }
} finally {
    Remove-Item -LiteralPath $file.FullName
}
'TLC text trace regressions passed'
