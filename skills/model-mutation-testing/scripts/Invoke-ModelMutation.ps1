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
$native = "$PSScriptRoot/../../tla-modeling/scripts"
. "$native/VerificationCommon.ps1"
$planData = Read-SkillJson (Resolve-Artifact $ProjectRoot $Plan) "$PSScriptRoot/../schemas/mutation-plan.schema.json"
$work = New-RunDirectory $ProjectRoot $Output
$verificationPlan = $planData.verificationPlan
$verificationData = Read-SkillJson (Resolve-Artifact $ProjectRoot $verificationPlan) "$native/../schemas/verification-plan.schema.json"
$paths = @('coverage-policy.yaml', $verificationPlan, $verificationData.module, $verificationData.config) +
    $verificationData.dependencies + $verificationData.context
$inputs = [ordered]@{}
foreach ($path in @($Plan) + $paths) { $inputs[$path] = Get-Hash $ProjectRoot $path }
if (@($planData.mutations.id | Sort-Object -Unique).Count -ne $planData.mutations.Count -or
    'baseline' -in $planData.mutations.id) { throw 'Duplicate or reserved mutation ID' }
foreach ($mutation in $planData.mutations) {
    if ($mutation.Contains('review')) {
        $reference = $mutation.review.evidence
        $inputs[$reference] = Get-Hash $ProjectRoot $reference
    }
    $mapped = @($verificationData.properties | Where-Object id -in $mutation.propertyIds)
    if ($mapped.Count -ne $mutation.propertyIds.Count -or
        @($mutation.requirementIds | Where-Object { $_ -cnotin $mapped.requirementIds }).Count -or
        @($mutation.intentIds | Where-Object { $_ -cnotin $mapped.intentIds }).Count) {
        throw "Unmapped mutation obligation: $($mutation.id)"
    }
}

$checker = @{
    Jar = (Resolve-Path -LiteralPath $Jar -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Path)
    JarSha256 = $JarSha256; Java = $Java; TimeoutSeconds = $TimeoutSeconds; HeapMiB = $HeapMiB
}
if (-not $checker.Jar) { $checker.Jar = $Jar }
$baseline = & "$native/Invoke-TlaVerification.ps1" -ProjectRoot $ProjectRoot -Plan $verificationPlan -Output "$Output/baseline" @checker
$artifacts = [ordered]@{}
$baselineResult = "$Output/baseline/result.json"
$artifacts[$baselineResult] = Get-Hash $ProjectRoot $baselineResult
foreach ($key in $baseline.inputs.Keys) {
    if ($key.StartsWith("$Output/baseline/", [StringComparison]::Ordinal)) { $artifacts[$key] = $baseline.inputs[$key] }
}
$policy = $null
$policyDiagnostic = $null
try { $policy = Read-Policy $ProjectRoot } catch { $policyDiagnostic = $_.Exception.Message }

$records = foreach ($mutation in $planData.mutations) {
    $record = [ordered]@{
        id = $mutation.id; obligation = $mutation; status = 'unexecuted'; reason = $null
        mutantHash = $null; resultPath = $null; counterexample = $null; violation = $null
        violatedProperty = $null
    }
    if ($baseline.outcome -ne 'passed') { $record.reason = "Baseline: $($baseline.outcome)" }
    elseif ($mutation.disposition -eq 'exclude') { $record.reason = "Reviewed exclusion: $($mutation.review.rationale)" }
    else {
        try {
            Assert-Hashes $inputs $ProjectRoot @($Plan, $verificationPlan, 'coverage-policy.yaml')
            $relative = "$Output/$($mutation.id)"
            $copy = New-RunDirectory $ProjectRoot $relative
            foreach ($path in $paths) {
                $destination = Join-Path $copy $path
                $null = New-Item -ItemType Directory -Force -Path (Split-Path $destination)
                Copy-Item -LiteralPath (Resolve-Artifact $ProjectRoot $path) -Destination $destination -Force
                if ((Get-Hash $copy $path) -cne $inputs[$path]) { throw "Input changed during staging: $path" }
            }
            $target = Resolve-Artifact $copy $verificationData.module
            $source = [IO.File]::ReadAllText($target)
            # Match the reviewed literal once and preserve all text outside that span.
            $index = $source.IndexOf($mutation.before, [StringComparison]::Ordinal)
            if ($mutation.after -ceq $mutation.before -or $index -lt 0 -or
                $source.IndexOf($mutation.before, $index + 1, [StringComparison]::Ordinal) -ge 0) {
                $record.status = 'invalid'
                $record.reason = 'Edit must match exactly once and change the staged source'
            } else {
                $changed = $source.Remove($index, $mutation.before.Length).Insert($index, $mutation.after)
                [IO.File]::WriteAllText($target, $changed)
                $record.mutantHash = Get-Hash $copy $verificationData.module
                $run = & "$native/Invoke-TlaVerification.ps1" -ProjectRoot $copy -Plan $verificationPlan -Output run @checker
                $record.resultPath = "$relative/run/result.json"
                $artifacts[$record.resultPath] = Get-Hash $ProjectRoot $record.resultPath
                foreach ($key in $run.inputs.Keys) {
                    $artifacts["$relative/$key"] = $run.inputs[$key]
                }
                $record.violation = $run.violation
                $record.violatedProperty = $run.violatedProperty
                if ($run.counterexample) { $record.counterexample = "$relative/$($run.counterexample)" }
                $record.status = switch ($run.outcome) {
                    passed {
                        if ($mutation.disposition -eq 'equivalent') { 'equivalent' } else { 'surviving' }
                    }
                    violation {
                        $targetOperators = @($verificationData.properties | Where-Object id -in $mutation.propertyIds | ForEach-Object operator)
                        if ($run.violatedProperty -cin $targetOperators) { 'detected' }
                        else {
                            $record.reason = 'Violation did not identify a targeted property. Review or isolate the check.'
                            'unresolved'
                        }
                    }
                    invalid { 'invalid' }
                    timeout { 'timeout' }
                    default { 'tool-error' }
                }
                if (-not $record.reason) {
                    $record.reason = if ($record.status -eq 'equivalent') { $mutation.review.rationale } else { $run.diagnostic }
                }
            }
        } catch {
            $record.status = 'tool-error'
            $record.reason = $_.Exception.Message
        }
    }
    [pscustomobject]$record
}
$originalPreserved = $true
$evidenceFresh = $true
try { Assert-Hashes $inputs $ProjectRoot @($Plan, $verificationPlan, 'coverage-policy.yaml') }
catch { $originalPreserved = $false; $policyDiagnostic = $_.Exception.Message }
try { Assert-Hashes $artifacts $ProjectRoot @($baselineResult) }
catch { $evidenceFresh = $false; $policyDiagnostic = $_.Exception.Message }

$critical = @($records | Where-Object { $_.obligation.critical -and $_.status -notin @('detected','equivalent') })
$obligationStatus = if (-not $originalPreserved -or -not $evidenceFresh -or -not $policy -or $baseline.outcome -ne 'passed' -or
    @($records | Where-Object status -in @('tool-error','timeout')).Count) { 'blocked' }
elseif ($policy.formalVerification.requireCriticalModelMutationsDetected -and $critical.Count) { 'failed' }
elseif (@($records | Where-Object { $_.status -in @('unexecuted','invalid','unresolved') -and
    $_.obligation.disposition -ne 'exclude' }).Count) { 'pending' }
else { 'passed' }

$report = @{
    schemaVersion = 1; inputs = $inputs; artifacts = $artifacts; originalPreserved = $originalPreserved
    obligationStatus = $obligationStatus; policyStatus = 'pending'; diagnostic = $policyDiagnostic
    baseline = @{ outcome = $baseline.outcome; resultPath = $baselineResult }
    mutations = @($records)
}
Save-SkillJson $report (Join-Path $work 'mutation-report.json')
[pscustomobject]$report
