#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$Manifest,
    [Parameter(Mandatory)][string]$Output,
    [Parameter(Mandatory)][string]$Node,
    [Parameter(Mandatory)][string]$QuintCli,
    [ValidateRange(1,3600)][int]$TimeoutSeconds=180
)
. "$PSScriptRoot/../../tla-modeling/scripts/VerificationCommon.ps1"
$root = (Get-Item -LiteralPath $ProjectRoot).FullName
$nodePath = (Get-Command $Node -CommandType Application | Select-Object -First 1).Source
$cliPath = (Get-Item -LiteralPath $QuintCli).FullName
$manifestPath = Resolve-Artifact $root $Manifest
$null = & "$PSScriptRoot/../../literate-specification/scripts/Test-LiterateModel.ps1" -ProjectRoot $root -Manifest $manifestPath -InputsOnly
$model = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json -AsHashtable
if ($model.language -cne 'quint') { throw 'Expected a Quint literate manifest.' }
$backend = $model.verification.backend
$arguments = @($model.verification.arguments)
$names = '[A-Za-z_][A-Za-z_0-9]*(?:::[A-Za-z_][A-Za-z_0-9]*)*'
$options = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($argument in $arguments) {
    if ($argument -cnotmatch "^(--(?:main|init|step))=$names$" -and
        ($backend -cne 'apalache' -or $argument -cnotmatch '^(--max-steps)=[1-9][0-9]*$')) {
        throw "Unsupported verification argument: $argument"
    }
    if (-not $options.Add($Matches[1])) { throw "Duplicate verification argument: $argument" }
}
if ($backend -ceq 'apalache' -and -not $options.Contains('--max-steps')) {
    throw 'An explicit --max-steps bound is required for Apalache.'
}
if ($backend -ceq 'tlc' -and $model.verification.checkMode -cne 'exhaustive-finite') {
    throw 'The Quint TLC wrapper explores the finite state space without a depth limit.'
}
if ($model.verification.configuration.Count) { throw 'Custom backend configurations are outside this runner profile.' }
foreach ($property in $model.properties) {
    if ($property.symbol -cnotmatch "^$names$") { throw "Unsupported property symbol: $($property.symbol)" }
}

$work = New-RunDirectory $root $Output
$stage = New-RunDirectory $root "$Output/staged"
$inputs = [ordered]@{}
$inputs[$Manifest] = Get-Hash $root $Manifest
foreach ($dependency in $model.inputs.Keys) {
    $source = Resolve-Artifact $root $dependency
    $target = Join-Path $stage $dependency
    $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $target))
    Copy-Item -LiteralPath $source -Destination $target
    if ((Get-Hash $stage $dependency) -cne $model.inputs[$dependency]) { throw "Input changed during staging: $dependency" }
    $inputs[$dependency] = $model.inputs[$dependency]
}
$null = & "$PSScriptRoot/../../literate-specification/scripts/Export-LiterateModel.ps1" -Specification (Join-Path $stage $model.specification) -OutputRoot (Join-Path $stage $model.outputRoot)
foreach ($generated in $model.generated) {
    $relative = "$($model.outputRoot)/$($generated.path)"
    if ((Get-Hash $stage $relative) -cne $generated.sha256) { throw "Extraction changed: $relative" }
    $inputs[$relative] = $generated.sha256
}
Assert-Hashes $inputs $root @($Manifest, 'coverage-policy.yaml')

$commands = [Collections.Generic.List[object]]::new()
$gates = [Collections.Generic.List[object]]::new()
$versions = [ordered]@{ node='22.16.0'; quint='0.35.0'; apalache='0.62.4' }
function Invoke-QuintStep($Id, $Executable, [string[]]$Arguments) {
    $log = "$Output/$Id.log"
    $run = Invoke-CheckerProcess $Executable $Arguments $stage (Join-Path $root $log) $TimeoutSeconds
    $inputs[$log] = Get-Hash $root $log
    $commands.Add(@{ command=$run.command; exitCode=$run.exitCode; logPath=$log })
    $run.log = $log
    $run.text = [regex]::Replace((Get-Content -LiteralPath (Join-Path $root $log) -Raw), '\x1b\[[0-9;]*m', '')
    $run
}
function Add-QuintGate($Id, $Status, $Reason) {
    $gates.Add(@{id=$Id; status=$Status; reason=$Reason})
}

$nodeVersion = Invoke-QuintStep 'node-version' $nodePath @('--version')
$quintVersion = Invoke-QuintStep 'quint-version' $nodePath @($cliPath,'--version')
if ($nodeVersion.exitCode -ne 0 -or $nodeVersion.timedOut -or $nodeVersion.text.Trim() -cne "v$($versions.node)" -or
    $quintVersion.exitCode -ne 0 -or $quintVersion.timedOut -or $quintVersion.text.Trim() -cne $versions.quint) {
    throw 'Installed Node or Quint version does not match the pinned runner profile.'
}
$javaPath = (Get-Command java -CommandType Application | Select-Object -First 1).Source
$javaVersion = Invoke-QuintStep 'java-version' $javaPath @('-version')
if ($javaVersion.timedOut -or $javaVersion.exitCode -ne 0 -or $javaVersion.text -notmatch 'version "(21\.[^"]+)"') {
    throw 'Quint backend requires Java 21.'
}
$versions.java = $Matches[1]
$entry = $model.verification.entrypoint
$backendArgs = @()
if ($backend -ceq 'tlc') {
    $config = "$Output/tlc-runtime.json"
    '{"workers":1,"maxHeap":"-Xmx1024m","stackSize":"-Xss4m"}' | Set-Content -LiteralPath (Join-Path $root $config)
    $inputs[$config] = Get-Hash $root $config
    $backendArgs += "--tlc-config=$(Join-Path $root $config)"
}
$typecheck = Invoke-QuintStep 'typecheck' $nodePath @($cliPath,'typecheck',$entry)
$checked = -not $typecheck.timedOut -and $typecheck.exitCode -eq 0
Add-QuintGate 'typecheck' $(if ($checked) {'passed'} else {'blocked'}) 'Quint CLI typecheck of the staged extraction.'
$verified = $checked
foreach ($property in $model.properties) {
    $id = "$($property.kind)-$($property.id)"
    if (-not $checked -or ($property.kind -ceq 'temporal' -and $backend -cne 'tlc')) {
        Add-QuintGate $id 'blocked' 'Requires successful type checking and supported temporal semantics.'
        $verified = $false
        continue
    }
    $kindArgs = if ($property.kind -ceq 'temporal') { @('--no-invariant',"--temporal=$($property.symbol)") } else { @("--invariant=$($property.symbol)") }
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    try {
        $listener.Start()
        $port = $listener.LocalEndpoint.Port
    } finally { $listener.Stop() }
    $checkArgs = @($cliPath,'verify',$entry,"--backend=$backend",'--apalache-version=0.62.4',
        "--server-endpoint=localhost:$port",'--verbosity=3') + $arguments + $backendArgs + $kindArgs
    $run = Invoke-QuintStep $id $nodePath $checkArgs
    # The startup line excludes an unrelated pre-existing server.
    $pinnedBackend = $run.text -match '(?m)^# APALACHE version: 0\.62\.4\s'
    if ($backend -ceq 'tlc' -and $run.text -match '(?m)^(TLC2 Version [^\r\n]+)') {
        $versions["tlc/$id"] = $Matches[1]
        $quintHome = if ($env:QUINT_HOME) { $env:QUINT_HOME } else { Join-Path ([Environment]::GetFolderPath('UserProfile')) '.quint' }
        $jarHash = (Get-FileHash -LiteralPath (Join-Path $quintHome 'apalache-dist-0.62.4/apalache/lib/apalache.jar')).Hash.ToLowerInvariant()
        if ($versions.Contains('apalacheJarSha256') -and $versions.apalacheJarSha256 -cne $jarHash) {
            throw 'The backend JAR changed during checking.'
        }
        $versions.apalacheJarSha256 = $jarHash
    }
    if ($pinnedBackend -and -not $run.timedOut -and $run.exitCode -eq 0 -and $run.text -match '\[ok\] No violation found') {
        Add-QuintGate $id 'passed' "Quint $backend checked $($property.symbol)."
    } else {
        $verified = $false
        $expectedInvariant = [regex]::Escape($property.symbol.Replace('::','_'))
        if ($pinnedBackend -and -not $run.timedOut -and $run.exitCode -ne 0 -and $backend -ceq 'tlc' -and
            (($property.kind -ceq 'invariant' -and $run.text -match "(?m)^Error: Invariant (?:q_inv|(?:q_)?$expectedInvariant) is violated\.") -or
             ($property.kind -ceq 'temporal' -and $run.text -match '(?m)^Error: Temporal properties were violated'))) {
            Add-QuintGate $id 'failed' "Counterexample in $($run.log)."
        } else {
            Add-QuintGate $id 'blocked' "Checker did not establish a result. See $($run.log)."
        }
    }
}
Add-QuintGate 'model-check' $(if ($verified) {'passed'} else {'blocked'}) "$backend property runs ($($model.verification.checkMode))."
Add-QuintGate 'deadlock' 'pending' 'Quint TLC disables deadlock checks. Assess separately with the documented progress or terminal-state semantics.'
Assert-Hashes $inputs $root @($Manifest, 'coverage-policy.yaml')
$evidence = [ordered]@{
    schemaVersion=1; producer='quint-modeling'; phase='formal-verification'; inputs=$inputs
    status=$(if ($verified) {'pending'} else {'blocked'})
    assumptions=@($model.assumptions)
    limitations=@($model.limitations) + @("Model bounds: $($model.bounds.domain); $($model.bounds.extent).", 'Fairness is defined in the literate specification and requires review.', 'Checker evidence requires aggregation and deadlock assessment.')
    blockers=@($gates | Where-Object status -CEQ 'blocked' | ForEach-Object reason)
    toolVersions=$versions; commands=@($commands); gates=@($gates)
}
Save-SkillJson $evidence (Join-Path $work 'governance.json')
[pscustomobject]$evidence
