#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$Plan,
    [Parameter(Mandatory)][string]$Output,
    [Parameter(Mandatory)][string]$Node,
    [Parameter(Mandatory)][string]$QuintCli,
    [ValidateRange(1,3600)][int]$TimeoutSeconds=180
)
$skills = "$PSScriptRoot/../.."
. "$skills/tla-modeling/scripts/VerificationCommon.ps1"
$root = (Get-Item -LiteralPath $ProjectRoot).FullName
$quint = "$skills/quint-modeling/scripts/Invoke-QuintVerification.ps1"
$planData = Read-SkillJson (Resolve-Artifact $root $Plan) "$PSScriptRoot/../schemas/mutation-plan.schema.json"
$manifest = $planData.verificationPlan
$manifestFile = Resolve-Artifact $root $manifest
$null = & "$skills/literate-specification/scripts/Test-LiterateModel.ps1" -ProjectRoot $root -Manifest $manifestFile -InputsOnly
$model = Get-Content -LiteralPath $manifestFile -Raw | ConvertFrom-Json -AsHashtable
if ($model.language -cne 'quint' -or $model.verification.backend -cne 'tlc') {
    throw 'Mutation attribution currently requires the Quint TLC backend.'
}
$policy = Read-Policy $root
$inputs = [ordered]@{}
$paths = @($Plan,$manifest) + @($model.inputs.Keys) + @($model.generated | ForEach-Object { "$($model.outputRoot)/$($_.path)" })
$ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($mutation in $planData.mutations) {
    if (-not $ids.Add($mutation.id) -or $mutation.id -ieq 'baseline') { throw "Duplicate or reserved mutation ID: $($mutation.id)" }
    $action = @($model.actions | Where-Object id -CEQ $mutation.action)
    $properties = @($model.properties | Where-Object { $_.id -cin $mutation.propertyIds })
    if ($action.Count -ne 1 -or $properties.Count -ne $mutation.propertyIds.Count -or
        @($mutation.requirementIds | Where-Object { $_ -cnotin $action[0].requirementIds }).Count -or
        @($mutation.intentIds | Where-Object { $_ -cnotin $properties.propertyIntentIds }).Count) {
        throw "Unresolved mutation traceability: $($mutation.id)"
    }
    if ($mutation.Contains('review')) { $paths += $mutation.review.evidence }
}
foreach ($path in ($paths | Sort-Object -CaseSensitive -Unique)) { $inputs[$path] = Get-Hash $root $path }
$work = New-RunDirectory $root $Output
$checker = @{ Node=$Node; QuintCli=$QuintCli; TimeoutSeconds=$TimeoutSeconds }
$artifacts = [ordered]@{}
function Add-RunArtifacts($Prefix, $Evidence) {
    $resultPath = "$Prefix/governance.json"
    $artifacts[$resultPath] = Get-Hash $root $resultPath
    foreach ($path in $Evidence.inputs.Keys) {
        $relative = if ($Prefix -ceq "$Output/baseline") { $path } else {
            "$($Prefix.Substring(0,$Prefix.LastIndexOf('/')))/$path"
        }
        if ($relative -cnotin $inputs.Keys) { $artifacts[$relative] = $Evidence.inputs[$path] }
    }
}
$baselinePath = "$Output/baseline"
$baseline = & $quint -ProjectRoot $root -Manifest $manifest -Output $baselinePath @checker
Add-RunArtifacts $baselinePath $baseline
$baselinePassed = @($baseline.gates | Where-Object { $_.id -ceq 'model-check' -and $_.status -ceq 'passed' }).Count -eq 1
$records = @(foreach ($mutation in $planData.mutations) {
    $record = [ordered]@{
        id=$mutation.id; obligation=$mutation; status='unexecuted'; reason=$null
        mutantHash=$null; resultPath=$null; counterexample=$null; violation=$null; violatedProperty=$null
    }
    if (-not $baselinePassed) { $record.reason = 'Baseline did not pass.' }
    elseif ($mutation.disposition -ceq 'exclude') { $record.reason = $mutation.review.rationale }
    else {
        $relative = "$Output/$($mutation.id)"
        $stage = New-RunDirectory $root $relative
        try {
            Assert-Hashes $inputs $root @($Plan,$manifest)
            foreach ($path in $model.inputs.Keys) {
                $destination = Join-Path $stage $path
                $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
                Copy-Item -LiteralPath (Resolve-Artifact $root $path) -Destination $destination
                if ((Get-Hash $stage $path) -cne $inputs[$path]) { throw "Input changed during staging: $path" }
            }
            $sourcePath = Resolve-Artifact $stage $model.specification
            $text = [IO.File]::ReadAllText($sourcePath)
            $index = $text.IndexOf($mutation.before,[StringComparison]::Ordinal)
            if ($index -lt 0 -or $mutation.before -ceq $mutation.after -or
                $text.IndexOf($mutation.before,$index + 1,[StringComparison]::Ordinal) -ge 0) {
                $record.status = 'invalid'
                $record.reason = 'The edit must change exactly one reviewed literal in the Markdown.'
            } else {
                [IO.File]::WriteAllText($sourcePath,$text.Remove($index,$mutation.before.Length).Insert($index,$mutation.after))
                $candidate = Get-Content -LiteralPath $manifestFile -Raw | ConvertFrom-Json -AsHashtable
                $candidate.evidence = @()
                $candidate.inputs[$model.specification] = Get-Hash $stage $model.specification
                $outputs = @(& "$skills/literate-specification/scripts/Export-LiterateModel.ps1" -Specification $sourcePath -OutputRoot (Join-Path $stage $model.outputRoot))
                if (($outputs.Path -join ',') -cne ($model.generated.path -join ',')) { throw 'Mutation changed the output inventory.' }
                $candidate.generated = @($outputs | ForEach-Object { @{path=$_.Path; sha256=$_.Sha256} })
                $changed = @($candidate.generated | Where-Object { $_.sha256 -cnotin $model.generated.sha256 })
                if (-not $changed.Count) { throw 'The Markdown edit did not change extracted source.' }
                $record.mutantHash = $candidate.inputs[$model.specification]
                $destination = Join-Path $stage $manifest
                $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
                Save-SkillJson $candidate $destination
                $prefix = "$relative/run"
                $run = & $quint -ProjectRoot $stage -Manifest $manifest -Output run @checker
                $record.resultPath = "$prefix/governance.json"
                Add-RunArtifacts $prefix $run
                $violations = @($model.properties | Where-Object {
                    "$($_.kind)-$($_.id)" -cin @($run.gates | Where-Object status -CEQ 'failed' | ForEach-Object id)
                })
                $target = @($violations | Where-Object { $_.id -cin $mutation.propertyIds } | Select-Object -First 1)
                if ($target.Count) {
                    $property = $target[0]
                    $record.status = 'detected'
                    $record.violation = if ($property.kind -ceq 'invariant') { 'safety' } else { 'liveness' }
                    $record.violatedProperty = $property.symbol
                    $record.counterexample = "$prefix/$($property.kind)-$($property.id).log"
                } elseif (@($run.gates | Where-Object { $_.id -ceq 'model-check' -and $_.status -ceq 'passed' }).Count) {
                    $record.status = if ($mutation.disposition -ceq 'equivalent') { 'equivalent' } else { 'surviving' }
                    if ($record.status -ceq 'equivalent') { $record.reason = $mutation.review.rationale }
                } else {
                    $record.status = 'unresolved'
                    $record.reason = 'No targeted property violation was established. Inspect the checker results.'
                }
            }
        } catch {
            $record.status = 'tool-error'
            $record.reason = $_.Exception.Message
        }
    }
    [pscustomobject]$record
})
Assert-Hashes $inputs $root @($Plan,$manifest)
Assert-Hashes $artifacts $root @("$baselinePath/governance.json")
$status = if (-not $baselinePassed -or @($records | Where-Object status -CEQ 'tool-error').Count) { 'blocked' }
elseif ($policy.formalVerification.requireCriticalModelMutationsDetected -and
    @($records | Where-Object { $_.obligation.critical -and $_.status -cnotin @('detected','equivalent') }).Count) { 'failed' }
elseif (@($records | Where-Object { $_.status -cnotin @('detected','equivalent','surviving') -and $_.obligation.disposition -cne 'exclude' }).Count) { 'pending' }
else { 'passed' }
$report = @{
    schemaVersion=1; inputs=$inputs; artifacts=$artifacts; originalPreserved=$true
    obligationStatus=$status; policyStatus='pending'; diagnostic=$null
    baseline=@{outcome=$(if ($baselinePassed) {'passed'} else {'blocked'}); resultPath="$baselinePath/governance.json"}
    mutations=$records
}
$outputJson = ConvertTo-Json -InputObject $report -Depth 50
if (-not (Test-Json -Json $outputJson -SchemaFile "$PSScriptRoot/../schemas/mutation-report.schema.json")) {
    throw 'Mutation report violates the shared schema.'
}
$outputJson | Set-Content -LiteralPath (Join-Path $work 'mutation-report.json') -Encoding utf8
[pscustomobject]$report
