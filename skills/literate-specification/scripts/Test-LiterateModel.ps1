#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$Manifest,
    [string]$GovernanceRoot = [IO.Path]::GetFullPath("$PSScriptRoot/../../verification-governance"),
    [string]$RequirementsRoot = [IO.Path]::GetFullPath("$PSScriptRoot/../../requirements-engineering"),
    [switch]$RequireEvidence, [switch]$InputsOnly
)

if ($InputsOnly -and $RequireEvidence) { throw 'InputsOnly cannot be combined with RequireEvidence.' }
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot/LiterateModel.ps1"

function Require-Input([string]$Path) {
    if (-not $model.inputs.Contains($Path)) { throw "Missing manifest input: $Path" }
}

function Add-ModelId([string]$Id) {
    if (-not $modelIds.Add($Id)) { throw "Duplicate model ID: $Id" }
}

function Assert-Gate($Report, [string]$Id) {
    $gate = @($Report.gates | Where-Object { $_.id -ceq $Id })
    if ($gate.Count -ne 1 -or $gate[0].status -cne 'passed') { throw "Missing or unpassed formal gate: $Id" }
}

$requiredSections = @(
    'Purpose, scope and boundaries',
    'Requirement and property intent traceability',
    'Actors and state ownership',
    'State and initialization',
    'Actions, guards and transitions',
    'Atomicity boundaries',
    'Safety invariants',
    'Liveness properties',
    'Fairness assumptions',
    'Failure and recovery',
    'Concurrency scenarios',
    'Abstractions and bounds',
    'Implementation observables',
    'Known limitations',
    'Executable formal source'
)
$root = (Get-Item -LiteralPath $ProjectRoot).FullName
Assert-DirectoryChain $root
$raw = Get-Content -LiteralPath $Manifest -Raw
try {
    if (-not (Test-Json -Json $raw -SchemaFile "$PSScriptRoot/../schemas/model-manifest.schema.json")) {
        throw 'Model manifest schema rejected the document.'
    }
} catch { throw "Invalid model manifest schema: $($_.Exception.Message)" }
$model = ConvertFrom-Json -InputObject $raw -AsHashtable
if ($model.illustrative -and ($RequireEvidence -or $model.evidence.Count)) {
    throw 'Illustrative models cannot claim project verification evidence.'
}

$manifestPath = (Get-Item -LiteralPath $Manifest).FullName
$manifestRelative = [IO.Path]::GetRelativePath($root, $manifestPath).Replace('\','/')
Assert-PortablePath $manifestRelative
Assert-PortablePath $model.outputRoot
$mandatory = @('coverage-policy.yaml', $model.specification, $model.requirementsArtifact, $model.architectureArtifact) +
    $model.verification.configuration
foreach ($dependency in $mandatory) { Require-Input $dependency }
if ($model.inputs.Contains($manifestRelative) -or @($model.evidence | Where-Object { $model.inputs.Contains($_) }).Count) {
    throw 'Manifest inputs cannot include the manifest or its output evidence records.'
}
foreach ($inputPath in $model.inputs.Keys) { Assert-PortablePath $inputPath }
$hashes = & "$GovernanceRoot/scripts/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths (@($model.inputs.Keys) + $manifestRelative) |
    ConvertFrom-Json -AsHashtable
foreach ($inputPath in $model.inputs.Keys) {
    if ($hashes[$inputPath] -cne $model.inputs[$inputPath]) { throw "Stale manifest input: $inputPath" }
}
$policyResult = & "$GovernanceRoot/scripts/Test-CoveragePolicy.ps1" -ProjectRoot $root -RequireApproved:$RequireEvidence
$policy = ConvertFrom-Yaml -Yaml (Get-Content -LiteralPath (Join-Path $root 'coverage-policy.yaml') -Raw) -Ordered
if ($model.language -cnotin $policy.formalModeling.supportedLanguages -or
    ($model.language -ceq 'tla' -and -not $policy.formalModeling.allowNativeTla)) {
    throw "Policy does not allow formal language: $($model.language)"
}

$requirementsFile = Join-Path $root $model.requirementsArtifact
if ([IO.Path]::GetExtension($requirementsFile) -ceq '.md') {
    $text = Get-Content -LiteralPath $requirementsFile -Raw
    if ($text -cnotmatch '(?m)^Readiness(?: recorded at migration)?: ready\.\r?$') {
        throw 'Model requires a ready Markdown requirements document.'
    }
    $requirements = @{ requirements = @(
        foreach ($section in [regex]::Matches($text, '(?ms)^## ([A-Z][A-Z0-9-]+)\r?$\n(.*?)(?=^## |\z)')) {
            $body = $section.Groups[2].Value
            $applicability = [regex]::Match($body, '(?m)^\*\*Formal applicability\*\* ([a-z-]+)\.')
            $properties = @(
                foreach ($entry in [regex]::Matches($body, '(?m)^- \*\*([A-Z][A-Z0-9-]+)\*\* \((safety|liveness|deadlock)\) ')) {
                    @{ id = $entry.Groups[1].Value; classification = $entry.Groups[2].Value }
                }
            )
            @{ id = $section.Groups[1].Value; formalVerification = @{
                applicability = $applicability.Groups[1].Value; propertyIntent = $properties
            } }
        }
    ) }
} else {
    & "$GovernanceRoot/scripts/Test-FeatureContext.ps1" -ProjectRoot $root -RequirementsPath $model.requirementsArtifact -Inputs $model.inputs
    $requirements = Get-Content -LiteralPath $requirementsFile -Raw | ConvertFrom-Json -AsHashtable
    if ($requirements.schemaVersion -ne 2 -or $requirements.readiness -cne 'ready' -or
        $requirements.illustrative -ne $model.illustrative) {
        throw 'Model requires a ready v2 requirements artifact with matching illustrative status.'
    }
    $requirementsArgs = @{ Path=$requirementsFile; ProjectRoot=$root; Illustrative=$model.illustrative; RequireApprovedPolicy=$RequireEvidence.IsPresent }
    $null = & "$RequirementsRoot/scripts/Test-Requirements.ps1" @requirementsArgs
}

$selected = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$intent = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
foreach ($id in $model.requirementIds) {
    $requirement = @($requirements.requirements | Where-Object { $_.id -ceq $id })
    if ($requirement.Count -ne 1) { throw "Unknown requirement: $id" }
    if ($requirement[0].formalVerification.applicability -cne 'candidate') { throw "Requirement is outside formal scope: $id" }
    [void]$selected.Add($id)
    foreach ($property in $requirement[0].formalVerification.propertyIntent) {
        $intent.Add($property.id, $property.classification)
    }
}

$specPath = Join-Path $root $model.specification
$source = Read-LiterateSource $specPath
foreach ($section in $requiredSections) {
    if (-not $source.Sections.ContainsKey($section) -or -not $source.Sections[$section].ToString().Trim()) {
        throw "Missing or empty specification section: $section"
    }
}
$traceability = $source.Sections['Requirement and property intent traceability'].ToString()
$modelIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$symbols = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$actions = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$coveredIntents = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
Add-ModelId $model.modelId
foreach ($action in $model.actions) {
    Add-ModelId $action.id
    if (-not $symbols.Add($action.symbol)) { throw "Duplicate formal symbol: $($action.symbol)" }
    [void]$actions.Add($action.id)
    foreach ($id in $action.requirementIds) {
        if (-not $selected.Contains($id)) { throw "Unknown action requirement reference: $id" }
    }
}
foreach ($property in $model.properties) {
    Add-ModelId $property.id
    if (-not $symbols.Add($property.symbol)) { throw "Duplicate formal symbol: $($property.symbol)" }
    foreach ($id in $property.propertyIntentIds) {
        if (-not $intent.ContainsKey($id)) { throw "Unknown property intent reference: $id" }
        $classification = $intent[$id]
        if (($classification -ceq 'safety' -and $property.kind -cne 'invariant') -or
            ($classification -ceq 'liveness' -and $property.kind -cne 'temporal')) {
            throw "Property kind disagrees with requirement intent: $id"
        }
        [void]$coveredIntents.Add($id)
        if (-not $traceability.Contains(([string][char]96 + $id + [char]96))) { throw "Specification traceability omits: $id" }
    }
}
foreach ($id in $selected) {
    if (-not $traceability.Contains(([string][char]96 + $id + [char]96))) { throw "Specification traceability omits: $id" }
}
foreach ($id in $intent.Keys) {
    if (-not $coveredIntents.Contains($id)) { throw "Property intent has no mapped formal property: $id" }
}
if ($policy.formalVerification.requireIndependentInvariants -and
    -not @($model.properties | Where-Object kind -CEQ 'invariant').Count) {
    throw 'Policy requires at least one invariant for independent review.'
}
foreach ($observable in $model.observables) {
    Add-ModelId $observable.id
    foreach ($actionId in $observable.actionIds) {
        if (-not $actions.Contains($actionId)) { throw "Unknown observable action reference: $actionId" }
    }
}

$outputs = @(& "$PSScriptRoot/Export-LiterateModel.ps1" -Specification $specPath -OutputRoot (Join-Path $root $model.outputRoot) -Check)
if ($model.generated.Count -ne $outputs.Count) { throw 'Generated artifact inventory differs from Markdown.' }
$generatedPaths = @(for ($index = 0; $index -lt $outputs.Count; $index++) {
    $expected = $outputs[$index]
    $recorded = $model.generated[$index]
    if ($recorded.path -cne $expected.Path -or $recorded.sha256 -cne $expected.Sha256) {
        throw "Generated artifact inventory or hash differs: $($expected.Path)"
    }
    if ($expected.Language -cne $model.language -and -not ($model.language -ceq 'tla' -and $expected.Language -ceq 'tlacfg')) {
        throw "Generated language conflicts with manifest: $($expected.Path)"
    }
    "$($model.outputRoot)/$($expected.Path)"
})
$extension = if ($model.language -ceq 'quint') { '.qnt' } else { '.tla' }
if ($model.verification.entrypoint -cnotin $generatedPaths -or
    [IO.Path]::GetExtension($model.verification.entrypoint) -cne $extension) {
    throw 'Verification entrypoint must be a generated module of the declared language.'
}
if ($model.language -ceq 'tla' -and ($model.verification.backend -cne 'tlc' -or
    -not @($model.verification.configuration | Where-Object { $_ -cin $generatedPaths -and $_.EndsWith('.cfg') }).Count)) {
    throw 'Native TLA+ requires TLC and a generated configuration.'
}
if ($model.verification.backend -ceq 'apalache' -and $model.verification.checkMode -cne 'bounded') {
    throw 'The Apalache backend uses bounded mode in this manifest profile.'
}

$requiredInputs = @(@($model.inputs.Keys) + $generatedPaths + $manifestRelative | Sort-Object -Unique)
if ($RequireEvidence -and -not $model.evidence.Count) { throw 'Missing formal verification evidence.' }
$evidencePaths = if (-not $InputsOnly) { $model.evidence }
$statuses = @(foreach ($path in $evidencePaths) {
    Assert-PortablePath $path
    $null = & "$GovernanceRoot/scripts/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths @($path)
    $reportPath = Join-Path $root $path
    $result = & "$GovernanceRoot/scripts/Test-VerificationEvidence.ps1" -ProjectRoot $root -Path $reportPath -RequiredInputs $requiredInputs
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -AsHashtable
    if ($report.phase -cne 'formal-verification') { throw "Wrong evidence phase: $path" }
    if ($RequireEvidence -and $result.Status -cne 'passed') { throw "Formal evidence is not passed: $path" }
    if ($result.Status -ceq 'passed') {
        $formal = $policy.formalVerification
        $obligations = [ordered]@{
            typecheck = $formal.requireModelTypeCheckingWhenSupported
            'model-check' = $formal.requireModelChecking
            deadlock = $formal.requireDeadlockAssessment
            mutation = $formal.requireCriticalModelMutationsDetected
            'mutation-baseline' = $formal.requireModelMutationBaselineIsolation
            'mutation-survivors' = $formal.requireSurvivingModelMutationClassification
            counterexamples = $formal.requireCounterexampleDisposition
        }
        foreach ($gate in $obligations.Keys) {
            if ($obligations[$gate]) { Assert-Gate $report $gate }
        }
        foreach ($prop in $model.properties) {
            if (($prop.kind -ceq 'invariant' -and $formal.allApplicableInvariantsMustPass) -or
                ($prop.kind -ceq 'temporal' -and $formal.allApplicableTemporalPropertiesMustPass)) {
                Assert-Gate $report "$($prop.kind)-$($prop.id)"
            }
        }
        if ($formal.requireDocumentedVerificationLimitations -and -not $report.limitations.Count) {
            throw 'Passing evidence must document verification limitations.'
        }
    }
    $result.Status
})
$evidence = if (-not $statuses.Count) { 'pending' } elseif ($statuses.Count -eq 1) { $statuses[0] } else { 'review-multiple' }
if ($RequireEvidence) { $evidence = 'passed-records' }
[pscustomobject]@{ ModelId=$model.modelId; Structure='valid'; Policy=$policyResult.Status; Evidence=$evidence }
