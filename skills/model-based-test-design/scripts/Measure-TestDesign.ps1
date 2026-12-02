#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$Plan,
    [ValidateRange(1,100000)][int]$MaxAssignments=10000,
    [switch]$SuggestRows
)
$governance = "$PSScriptRoot/../../verification-governance/scripts"
. "$governance/Common.ps1"
. "$PSScriptRoot/Combinations.ps1"

function Read-DesignRecord([string]$Json,[string]$Kind) {
    Assert-UniqueJsonKeys $Json
    if (-not (Test-Json -Json $Json -SchemaFile "$PSScriptRoot/../schemas/$Kind.schema.json")) { throw "Invalid $Kind" }
    ConvertFrom-Json -InputObject $Json -AsHashtable
}
function Index-Records($Records) {
    $index = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($record in $Records) {
        if (-not $index.TryAdd($record.id,$record)) { throw "Duplicate ID: $($record.id)" }
    }
    return ,$index
}
function Get-Risk($Ids) {
    $highest = 0
    foreach ($id in $Ids) {
        if (-not $requirements.ContainsKey($id)) { throw "Unknown requirement: $id" }
        $highest = [Math]::Max($highest,[array]::IndexOf($risks,$requirements[$id].risk.level))
    }
    $risks[$highest]
}
function Measure-Targets($Ids,$Covered,[string]$Name,[decimal]$Threshold) {
    $missing = @($Ids | Where-Object { -not $Covered.Contains($_) })
    $total = @($Ids).Count
    if (-not $total) {
        if (-not $p.emptyMetrics.Contains($Name)) { throw "Empty denominator needs justification: $Name" }
        return @{covered=0;total=0;uncovered=@();threshold=$Threshold;status='not-applicable';reason=$p.emptyMetrics[$Name]}
    }
    $count = $total - $missing.Count
    @{covered=$count;total=$total;uncovered=$missing;threshold=$Threshold;status=$(if (100*$count -ge $Threshold*$total) {'passed'} else {'unmet'})}
}

$raw = Get-Content -LiteralPath $Plan -Raw
$p = Read-DesignRecord $raw 'test-plan'
$policy = Read-Policy $ProjectRoot
$required = @('coverage-policy.yaml',$p.requirementsPath) + $p.architecturePaths
foreach ($model in $p.modelInputs) { $required += @($model.manifest,$model.verification,$model.mutation) + $model.dependencies }
Assert-Hashes $p.inputs $ProjectRoot $required
& "$governance/Test-FeatureContext.ps1" -ProjectRoot $ProjectRoot -RequirementsPath $p.requirementsPath -Inputs $p.inputs
$requirementFile = Resolve-Artifact $ProjectRoot $p.requirementsPath
$readiness = & "$PSScriptRoot/../../requirements-engineering/scripts/Test-Requirements.ps1" -Path $requirementFile -ProjectRoot $ProjectRoot -Illustrative:$p.illustrative
if ($readiness.Readiness -cne 'ready') { throw 'Requirements are not ready' }
$document = Get-Content -LiteralPath $requirementFile -Raw | ConvertFrom-Json -AsHashtable
if ($document.schemaVersion -ne 2) { throw 'Structured EARS v2 is required' }
$requirements = Index-Records $document.requirements
$risks = @('low','medium','high','critical')
$targets = Index-Records $p.targets
$domains = Index-Records $p.domains
$validated = @(foreach ($item in $p.obligations) {
    @{kind=$item.kind; record=(Read-DesignRecord (ConvertTo-Json -InputObject $item.record -Depth 100) $item.kind)}
})
$null = Index-Records @($validated | ForEach-Object { $_.record })
$covered = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)

$knownIntents = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
$acceptance = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
foreach ($r in $document.requirements) {
    if (-not $targets.ContainsKey($r.id) -or $targets[$r.id].kind -cne 'requirement') { throw "Missing requirement target: $($r.id)" }
    foreach ($criterion in $r.acceptanceCriteria) {
        $acceptance.Add($criterion.id,$r.id)
        if (-not $targets.ContainsKey($criterion.id) -or $targets[$criterion.id].kind -cne 'acceptance') { throw "Missing acceptance target: $($criterion.id)" }
    }
    foreach ($intent in $r.formalVerification.propertyIntent) {
        $knownIntents.Add($intent.id,$r.id)
        if ($intent.classification -ceq 'safety' -and (-not $targets.ContainsKey($intent.id) -or $targets[$intent.id].kind -cne 'invariant')) {
            throw "Missing invariant target: $($intent.id)"
        }
    }
}
foreach ($t in $p.targets) {
    $null = Get-Risk $t.requirements
    if (-not $p.inputs.Contains($t.source)) { throw "Missing target source input: $($t.source)" }
    if ($t.kind -ceq 'requirement' -and ($t.requirements.Count -ne 1 -or $t.id -cne $t.requirements[0])) { throw "Invalid requirement target: $($t.id)" }
    if ($t.kind -ceq 'acceptance' -and (-not $acceptance.ContainsKey($t.id) -or $acceptance[$t.id] -cnotin $t.requirements)) { throw "Invalid acceptance target: $($t.id)" }
    if ($t.kind -ceq 'invariant' -and $knownIntents.ContainsKey($t.id) -and $knownIntents[$t.id] -cnotin $t.requirements) { throw "Invalid invariant target: $($t.id)" }
    if ($t.Contains('exclusion') -and $t.kind -cin @('requirement','acceptance')) { throw "Cannot exclude approved requirement or acceptance criterion: $($t.id)" }
}

$modelLimits = [Collections.Generic.List[string]]::new()
foreach ($m in $p.modelInputs) {
    $manifest = Read-DesignRecord (Get-Content -LiteralPath (Resolve-Artifact $ProjectRoot $m.manifest) -Raw) 'model-inventory'
    Assert-Hashes $manifest.inputs $ProjectRoot (@($p.requirementsPath,'coverage-policy.yaml') + $p.architecturePaths + $m.dependencies)
    $null = Index-Records $manifest.targets
    foreach ($entry in $manifest.targets) {
        if (-not $targets.ContainsKey($entry.id) -or $targets[$entry.id].kind -cne $entry.kind -or
            $targets[$entry.id].source -cne $entry.source -or @($entry.requirements | Where-Object { $_ -cnotin $targets[$entry.id].requirements }).Count) {
            throw "Missing or inconsistent model target: $($entry.id)"
        }
    }
    foreach ($phase in @('formal-verification','formal-mutation')) {
        $evidence = if ($phase -ceq 'formal-verification') { $m.verification } else { $m.mutation }
        $evidencePath = Resolve-Artifact $ProjectRoot $evidence
        $phaseRecord = Read-Record $evidencePath 'verification-evidence.schema.json'
        if ($phaseRecord.phase -cne $phase) { throw "Wrong model evidence phase for $evidence (expected $phase)" }
        $result = & "$governance/Test-VerificationEvidence.ps1" -ProjectRoot $ProjectRoot -Path $evidencePath -RequiredInputs (@($m.manifest,$p.requirementsPath) + $p.architecturePaths + $m.dependencies)
        if ($result.Status -cne 'passed') { $modelLimits.Add("Model evidence is $($result.Status): $evidence") }
        elseif (-not $p.illustrative -and $phase -ceq 'formal-verification' -and
            -not @($phaseRecord.gates | Where-Object { $_.id -ceq 'aggregate-formal-verification' -and $_.status -ceq 'passed' }).Count) {
            throw "Model handover requires aggregate formal verification evidence: $evidence"
        }
    }
}
if (-not $p.illustrative -and @($document.requirements | Where-Object { $_.formalVerification.applicability -ceq 'candidate' }).Count -and -not $p.modelInputs.Count) {
    throw 'Missing model inputs for formal candidates'
}

foreach ($item in $validated) {
    $o = $item.record
    if ((Get-Risk $o.requirements) -cne $o.risk) { throw "Inconsistent risk: $($o.id)" }
    $profile = $policy.riskProfiles[$o.risk]
    foreach ($id in $o.targets) {
        if (-not $targets.ContainsKey($id)) { throw "Unknown target: $id" }
        if ($targets[$id].Contains('exclusion') -or @($targets[$id].requirements | Where-Object { $_ -cnotin $o.requirements }).Count) {
            throw "Incompatible target: $id"
        }
        if ($item.kind -cne 'mutation-obligation') { $null = $covered.Add($id) }
    }
    if ($item.kind -ceq 'property-obligation') {
        if ($o.iterations -lt $profile.propertyBasedIterations) { throw "Below policy property iterations: $($o.id)" }
        foreach ($id in $o.invariants) {
            if ($id -cnotin $o.targets -or $targets[$id].kind -cne 'invariant') { throw "Invalid invariant reference: $id" }
        }
    }
    if ($item.kind -ceq 'mutation-obligation') {
        if ($o.minimumScore -lt $profile.mutationScore) { throw "Below policy mutation score: $($o.id)" }
        foreach ($id in $o.detectionObligations) {
            if ($id -cnotin @($p.obligations | Where-Object kind -CNE 'mutation-obligation' | ForEach-Object { $_.record.id })) {
                throw "Unknown executable detection obligation: $id"
            }
        }
    }
    if ($o.Contains('domainId') -ne $o.Contains('assignment') -or ($o.Contains('domainId') -and -not $domains.ContainsKey($o.domainId))) {
        throw "Invalid domain reference or assignment: $($o.id)"
    }
}

$metrics = [ordered]@{}
$kinds = [ordered]@{requirementsCoverage='requirement';acceptanceCoverage='acceptance';invariantObligationCoverage='invariant';identifiedBoundaryCoverage='boundary';requiredTransitionCoverage='transition';counterexampleCoverage='counterexample'}
foreach ($name in $kinds.Keys) {
    $ids = @($p.targets | Where-Object { $_.kind -ceq $kinds[$name] -and -not $_.Contains('exclusion') } | ForEach-Object id)
    $threshold = if ($name -ceq 'acceptanceCoverage') { 100 } elseif ($name -ceq 'counterexampleCoverage') { 100*[int]$policy.testDesign.includeApplicableCounterexamples } else { $policy.testDesign[$name] }
    $metrics[$name] = Measure-Targets $ids $covered $name $threshold
}
$threshold = $policy.testDesign.feasibleCombinatorialCoverage
if (-not $p.domains.Count) { $metrics.feasibleCombinatorialCoverage = Measure-Targets @() $covered 'feasibleCombinatorialCoverage' $threshold }
$suggestions = [ordered]@{}
foreach ($d in $p.domains) {
    $strength = $policy.riskProfiles[(Get-Risk $d.requirements)].combinatorialStrength
    $space = Get-FeasibleSpace $d $strength $MaxAssignments
    $assigned = @($p.obligations | Where-Object { $_.kind -ceq 'deterministic-case' -and $_.record['domainId'] -ceq $d.id })
    foreach ($item in $assigned) {
        if (@($d.requirements | Where-Object { $_ -cnotin $item.record.requirements }).Count) { throw "Assignment omits domain requirements: $($item.record.id)" }
    }
    $rows = @($assigned | ForEach-Object { $_.record.assignment })
    $entry = Measure-Combinations $space $rows
    $entry.requestedStrength = $strength
    $entry.effectiveStrength = $space.EffectiveStrength
    $entry.threshold = $threshold
    $entry.status = if (100*$entry.covered -ge $entry.total*$threshold) {'passed'} else {'unmet'}
    $metrics["feasibleCombinatorialCoverage/$($d.id)"] = $entry
    if ($policy.testDesign.preferExhaustiveWhenPractical -and $space.Rows.Count -le $d.exhaustiveLimit) {
        $full = Get-FeasibleSpace $d $space.Names.Count $MaxAssignments
        $metric = Measure-Combinations $full $rows
        $metric.threshold = 100
        $metric.status = if ($metric.covered -eq $metric.total) {'passed'} else {'unmet'}
        $metrics["exhaustiveCoverage/$($d.id)"] = $metric
    }
    if ($SuggestRows -and $p.improvementIteration -lt $policy.execution.maxImprovementIterations) {
        $limit = if ($policy.testDesign.preferExhaustiveWhenPractical) { $d.exhaustiveLimit } else { 0 }
        $suggestions[$d.id] = @(Select-CombinationRows $space $limit $rows)
    }
}
if ($SuggestRows) { return $suggestions }
$limits = @('Design coverage only. Review target applicability, exclusions and independent oracles before handover.')
$limits += @($modelLimits)
if ($policy.testDesign.requireMutationTestingObligations -and -not @($p.obligations | Where-Object kind -CEQ 'mutation-obligation').Count) {
    $limits += 'Missing implementation mutation obligations.'
}
$unmet = 'unmet' -in $metrics.Values.status -or $limits.Count -gt 1
$status = if ($unmet -and $p.improvementIteration -ge $policy.execution.maxImprovementIterations) {'blocked'}
    elseif ($p.illustrative -or $policy.approval.status -cne 'approved' -or $unmet) {'pending'}
    else {'passed'}
[ordered]@{
    schemaVersion=1;status=$status;policySha256=$p.inputs['coverage-policy.yaml']
    planSha256=(Get-FileHash -LiteralPath $Plan -Algorithm SHA256).Hash.ToLowerInvariant()
    inputs=$p.inputs;powerShell=$PSVersionTable.PSVersion.ToString();metrics=$metrics
    exclusions=@($p.targets | Where-Object { $_.Contains('exclusion') });limitations=$limits
}
