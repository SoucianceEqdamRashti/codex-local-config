#requires -Version 7.4
[CmdletBinding()]
param([string]$Quint, [string]$TlaToolsJar)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$skill = Split-Path $PSScriptRoot
$extract = Join-Path $skill 'scripts/Export-LiterateModel.ps1'
if (-not $Quint) {
    $command = Get-Command quint -CommandType Application -ErrorAction SilentlyContinue
    if ($command) { $Quint = $command.Source }
}
if ($Quint) { $Quint = (Get-Command $Quint -CommandType Application).Source }
if ($TlaToolsJar) { $TlaToolsJar = (Get-Item -LiteralPath $TlaToolsJar).FullName }
if (-not $Quint -and -not $TlaToolsJar) { throw 'No formal-language tool available. Supply Quint or tla2tools.jar.' }
$root = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) "literate-languages-$([guid]::NewGuid())")).FullName
Push-Location $root
try {
    if ($Quint) {
        $null = & $extract -Specification "$skill/examples/authentication.md" -OutputRoot $root
        & $Quint --version
        if ($LASTEXITCODE) { throw 'Quint version query failed.' }
        & $Quint typecheck 'Authentication.qnt'
        if ($LASTEXITCODE) { throw 'Quint typecheck failed.' }
        'PASS Quint typecheck (authentication)'
    } else { 'SKIP Quint typecheck: Quint is unavailable.' }

    if ($TlaToolsJar) {
        $java = (Get-Command java -CommandType Application).Source
        $null = & $extract -Specification "$skill/examples/transactional-outbox.md" -OutputRoot $root
        & $java -cp $TlaToolsJar tla2sany.SANY 'Outbox.tla'
        if ($LASTEXITCODE) { throw 'TLA+ SANY failed.' }
        'PASS TLA+ SANY (outbox)'
        $tlc = & $java -XX:+UseParallelGC -cp $TlaToolsJar tlc2.TLC -workers 1 -seed 1 -fp 0 -config 'Outbox.cfg' 'Outbox.tla'
        $tlc
        if ($LASTEXITCODE -or -not ($tlc -match 'Model checking completed\. No error has been found\.')) {
            throw 'TLC did not report successful model checking.'
        }
        'PASS TLC finite state and temporal checks (outbox)'
        $mutant = Join-Path $root 'mutant'
        $null = [IO.Directory]::CreateDirectory($mutant)
        $original = [IO.File]::ReadAllText((Join-Path $root 'Outbox.tla'))
        $changed = $original.Replace("order' = TRUE /\ intent' = TRUE", "order' = FALSE /\ intent' = FALSE")
        if ($changed -ceq $original) { throw 'The controlled mutation did not change the model.' }
        [IO.File]::WriteAllText((Join-Path $mutant 'Outbox.tla'), $changed)
        Copy-Item -LiteralPath 'Outbox.cfg' -Destination $mutant
        Push-Location $mutant
        try {
            $PSNativeCommandUseErrorActionPreference = $false
            $failure = & $java -XX:+UseParallelGC -cp $TlaToolsJar tlc2.TLC -workers 1 -seed 1 -fp 0 -config 'Outbox.cfg' 'Outbox.tla'
            if (-not $LASTEXITCODE -or -not ($failure -match 'Invariant Atomic is violated')) {
                $failure
                throw 'Expected the independent atomicity property to reject the controlled mutation.'
            }
            'PASS TLC detected isolated mutant that drops both durable writes'
        } finally { Pop-Location }
    } else { 'SKIP native TLA+ checks: tla2tools.jar was not supplied.' }
} finally {
    Pop-Location
    $resolved = (Get-Item -LiteralPath $root).FullName
    if ($resolved -ceq $root -and (Split-Path -Leaf $resolved) -like 'literate-languages-*') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
