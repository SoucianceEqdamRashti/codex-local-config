#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$Plan,
    [Parameter(Mandatory)][string]$Output,
    [Parameter(Mandatory)][string]$Jar,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$JarSha256,
    [string]$Java = 'java',
    [ValidateRange(1,3600)][int]$TimeoutSeconds = 60,
    [ValidateRange(128,32768)][int]$HeapMiB = 512
)
. "$PSScriptRoot/VerificationCommon.ps1"
$planData = Read-SkillJson (Resolve-Artifact $ProjectRoot $Plan) "$PSScriptRoot/../schemas/verification-plan.schema.json"
$work = New-RunDirectory $ProjectRoot $Output
$inputs = [ordered]@{}
$versions = [ordered]@{}
$commands = [Collections.Generic.List[object]]::new()
$gates = [Collections.Generic.List[object]]::new()
$result = [ordered]@{
    schemaVersion = 1; backend = 'native-tlc'; outcome = 'blocked'; policyStatus = 'pending'
    inputs = $inputs; toolVersions = $versions; commands = $commands; gates = $gates
    bounds = $planData.bounds; fairness = $planData.fairness; properties = $planData.properties
    timeoutSecondsPerCommand = $TimeoutSeconds; heapMiB = $HeapMiB; workingDirectory = "$Output/model"
    statistics = $null; violation = $null; violatedProperty = $null; counterexample = $null
    deadlock = 'pending'; diagnostic = $null
}
function Run-Stage([string]$Name, [string[]]$Arguments, [string]$Directory) {
    $log = "$Output/$Name.log"
    $execution = Invoke-CheckerProcess $javaPath $Arguments $Directory (Join-Path $work "$Name.log") $TimeoutSeconds
    $commands.Add(@{ command = $execution.command; exitCode = $execution.exitCode; logPath = $log })
    $inputs[$log] = Get-Hash $ProjectRoot $log
    $execution
}

try {
    foreach ($path in @('coverage-policy.yaml', $Plan, $planData.module, $planData.config) + $planData.dependencies + $planData.context) {
        $inputs[$path] = Get-Hash $ProjectRoot $path
    }
    $policy = Read-Policy $ProjectRoot
    if ('tla' -cnotin $policy.formalModeling.supportedLanguages -or -not $policy.formalModeling.allowNativeTla) {
        throw 'Project policy disallows native TLA+'
    }
    $result.policyStatus = $policy.approval.status
    $stage = New-Item -ItemType Directory -Path (Join-Path $work 'model')
    $names = @{}
    foreach ($path in @($planData.module, $planData.config) + $planData.dependencies) {
        $name = Split-Path $path -Leaf
        if ($names.ContainsKey($name)) { throw "Duplicate staged basename: $name" }
        $names[$name] = $true
        Copy-Item -LiteralPath (Resolve-Artifact $ProjectRoot $path) -Destination (Join-Path $stage.FullName $name)
        $stagedPath = "$Output/model/$name"
        $inputs[$stagedPath] = Get-Hash $ProjectRoot $stagedPath
        if ($inputs[$stagedPath] -cne $inputs[$path]) { throw "Input changed during staging: $path" }
    }

    $module = Split-Path $planData.module -Leaf
    $config = Split-Path $planData.config -Leaf
    $cfgText = (Get-Content -LiteralPath (Join-Path $stage.FullName $config) -Raw) -creplace '(?m)\\\*[^\r\n]*'
    if ($cfgText.Contains('(*') -or $cfgText.Contains('*)')) { throw 'Use line comments in the verification configuration' }
    $declared = @([regex]::Matches($cfgText, '(?m)^[ \t]*(INVARIANT|PROPERTY)[ \t]+([A-Za-z_][A-Za-z0-9_]*)[ \t]*\r?$'))
    $directives = @([regex]::Matches($cfgText, '\b(?:INVARIANTS?|PROPERT(?:Y|IES))\b'))
    if ($declared.Count -ne $directives.Count -or $declared.Count -ne $planData.properties.Count) {
        throw 'Declare each planned property once on its own INVARIANT or PROPERTY line'
    }
    $cfgKeys = 'SPECIFICATION|INIT|NEXT|CONSTANTS?|CONSTRAINTS?|ACTION_CONSTRAINTS?|SYMMETRY|VIEW|TYPE|TYPE_CONSTRAINT|CHECK_DEADLOCK|INVARIANT|PROPERTY|ALIAS|POSTCONDITION'
    foreach ($declaration in $declared) {
        $remaining = $cfgText.Substring($declaration.Index + $declaration.Length).TrimStart()
        if ($remaining -and $remaining -cnotmatch "^(?:$cfgKeys)(?:\s|$)") {
            throw 'Unexpected continuation after a property directive'
        }
    }
    if (@($planData.properties.id | Sort-Object -Unique).Count -ne $planData.properties.Count -or
        @($planData.properties.operator | Sort-Object -Unique).Count -ne $planData.properties.Count) {
        throw 'Duplicate planned property ID or operator'
    }
    # The skill config contract uses one named check per directive line.
    foreach ($property in $planData.properties) {
        $directive = if ($property.kind -eq 'invariant') { 'INVARIANT' } else { 'PROPERTY' }
        $operator = [regex]::Escape($property.operator)
        if ($cfgText -cnotmatch "(?m)^\s*$directive[ \t]+$operator[ \t]*\r?$") {
            throw "Missing dedicated $directive directive for $($property.operator)"
        }
    }
    $deadlockEnabled = $cfgText -cnotmatch '(?m)\bCHECK_DEADLOCK\s+FALSE\b'
    if ($policy.formalVerification.requireDeadlockAssessment -and -not $deadlockEnabled -and -not $planData['deadlockRationale']) {
        throw 'Disabled deadlock checking requires a documented assessment'
    }
    if (-not $deadlockEnabled) { $result.deadlock = 'review-required' }

    $javaPath = (Get-Command $Java -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $jarCopy = Join-Path $work 'tla2tools.jar'
    Copy-Item -LiteralPath $Jar -Destination $jarCopy
    $actualPin = Get-Hash $ProjectRoot "$Output/tla2tools.jar"
    if ($actualPin -cne $JarSha256.ToLowerInvariant()) { throw 'TLC jar SHA-256 pin mismatch' }
    $inputs["$Output/tla2tools.jar"] = $actualPin
    $versions.tla2tools = "SHA-256 $actualPin"
    $runtime = Run-Stage 'java' @('-version') $stage.FullName
    if ($runtime.timedOut -or $runtime.exitCode -ne 0) { throw 'Java version probe failed' }
    $versions.java = (Get-Content -LiteralPath (Join-Path $work 'java.log') | Where-Object { $_.Trim() } | Select-Object -First 1)
    $vm = @("-Xmx$($HeapMiB)m", '-Duser.language=en', '-Duser.country=US', '-Dfile.encoding=UTF-8', '-cp', $jarCopy)
    $sany = Run-Stage 'sany' ($vm + @('tla2sany.SANY', $module)) $stage.FullName
    $sanyLog = Get-Content -LiteralPath (Join-Path $work 'sany.log') -Raw
    if ($sany.timedOut) { $result.outcome = 'timeout' }
    elseif ($sanyLog -match '(?im)^[ \t*]*(Parse Error|Semantic errors(?::|\s*$)|Fatal errors|Abort messages:)') { $result.outcome = 'invalid' }
    elseif ($sany.exitCode -ne 0) { $result.outcome = 'tool-error' }
    else {
        $tlc = Run-Stage 'tlc' ($vm + @('tlc2.TLC', '-tool', '-workers', '1', '-fp', '0', '-config', $config, $module)) $stage.FullName
        $log = Get-Content -LiteralPath (Join-Path $work 'tlc.log') -Raw
        $version = [regex]::Match($log, '(?m)^TLC2 Version [^\r\n]+')
        if ($version.Success) { $versions.tla2tools = "$($version.Value), SHA-256 $actualPin" }
        $stats = [regex]::Match($log, '(?m)^([\d,]+) states generated, ([\d,]+) distinct states found, ([\d,]+) states left on queue\.')
        if ($stats.Success) {
            $result.statistics = @{
                generated = [long]($stats.Groups[1].Value.Replace(',',''))
                distinct = [long]($stats.Groups[2].Value.Replace(',',''))
                queued = [long]($stats.Groups[3].Value.Replace(',',''))
            }
        }
        if ($tlc.timedOut) { $result.outcome = 'timeout' }
        elseif ($tlc.exitCode -eq 0 -and $log -match '@!@!@STARTMSG 2193:' -and $result.statistics -and $result.statistics.distinct -gt 0 -and $result.statistics.queued -eq 0) {
            $result.outcome = 'passed'
            if ($deadlockEnabled) { $result.deadlock = 'passed' }
        } else {
            $result.outcome = 'tool-error'
            $invariant = [regex]::Match($log, '(?m)^Invariant (\w+) is violated')
            if ($tlc.exitCode -eq 12 -and $invariant.Success -and $log -match '@!@!@STARTMSG (2107|2110):') {
                $result.violation = 'safety'
                $result.violatedProperty = $invariant.Groups[1].Value
            } elseif ($tlc.exitCode -eq 13 -and $log -match '@!@!@STARTMSG (2108|2112|2116):') {
                $result.violation = 'liveness'
                $temporal = @($planData.properties | Where-Object kind -eq temporal)
                if ($temporal.Count -eq 1) {
                    $result.violatedProperty = $temporal[0].operator
                }
            } elseif ($tlc.exitCode -eq 11 -and $log -match '@!@!@STARTMSG 2114:') {
                $result.violation = 'deadlock'
                $result.deadlock = 'failed'
            }
            if ($result.violation) {
                $result.outcome = 'violation'
                $result.counterexample = "$Output/tlc.log"
            } elseif ($tlc.exitCode -in 150,151) { $result.outcome = 'invalid' }
        }
    }
    Assert-Hashes $inputs $ProjectRoot @($Plan, 'coverage-policy.yaml')
} catch {
    $result.outcome = 'blocked'
    $result.diagnostic = $_.Exception.Message
    $result.violatedProperty = $null
    $result.deadlock = 'pending'
}
$gateStatus = switch ($result.outcome) {
    passed { 'passed' }
    violation { 'failed' }
    invalid { 'failed' }
    default { 'blocked' }
}
$gates.Add(@{ id = 'native-tlc'; status = $gateStatus; reason = $result.outcome })
if ($result.outcome -ceq 'passed') {
    $gates.Add(@{ id = 'typecheck'; status = 'passed'; reason = 'SANY parsed and semantically analyzed the staged module. Native TLA+ has no static type checker.' })
    $gates.Add(@{ id = 'model-check'; status = 'passed'; reason = 'TLC completed the finite exploration with an empty state queue.' })
    foreach ($property in $result.properties) {
        $gates.Add(@{ id = "$($property.kind)-$($property.id)"; status = 'passed'; reason = "TLC checked $($property.operator)." })
    }
}
$gates.Add(@{ id = 'deadlock'; status = $(if ($result.deadlock -ceq 'review-required') { 'pending' } else { $result.deadlock }); reason = "TLC deadlock disposition: $($result.deadlock)." })
$gates.Add(@{ id = 'formal-policy-compliance'; status = 'pending'; reason = 'Review model obligations, bounds and policy before declaring compliance' })
Save-SkillJson $result (Join-Path $work 'result.json')
if ($inputs.Contains('coverage-policy.yaml')) {
    $evidence = @{
        schemaVersion = 1; producer = 'tla-modeling'; phase = 'formal-verification'; inputs = $inputs
        status = $(if ($gateStatus -eq 'passed') { 'pending' } else { $gateStatus })
        assumptions = @($planData.assumptions)
        limitations = @("Finite model bounds: $($planData.bounds)", 'Governance compliance requires project review.')
        blockers = @($result.diagnostic | Where-Object { $_ }); toolVersions = $versions; commands = $commands; gates = $gates
    }
    Save-SkillJson $evidence (Join-Path $work 'governance.json')
}
[pscustomobject]$result
