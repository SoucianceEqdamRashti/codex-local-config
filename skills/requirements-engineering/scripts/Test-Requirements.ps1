#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$ProjectRoot,
    [switch]$Illustrative,
    [switch]$RequireApprovedPolicy,
    [string[]]$EvidencePath = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-ProjectFile([string]$Reference) {
    if ([IO.Path]::IsPathRooted($Reference) -or $Reference -match '(^|[/\\])\.\.([/\\]|$)') {
        throw "Expected a project-relative input path: $Reference"
    }
    Join-Path $root $Reference
}

function Get-Sha256([string]$File) {
    (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Add-Id([string]$Id) {
    if (-not $ids.Add($Id)) { throw "Duplicate ID: $Id" }
}

function Test-EarsStatement($Requirement) {
    if ($version -eq 1) {
        $prefix = @{
            'ubiquitous' = '^(?!(?:Where|While|When|If)\s)'
            'event-driven' = '^When\s'
            'state-driven' = '^While\s'
            'unwanted-behavior' = '^If\s.+,\s+then\s'
            'optional-feature' = '^Where\s'
            'combined' = '^(?:Where|While)\s.+,\s+(?:while|when|if)\s'
        }[$Requirement.pattern]
        if ($Requirement.statement -cnotmatch $prefix -or $Requirement.statement -notmatch '\bshall\s+\S') {
            throw "EARS pattern mismatch: $($Requirement.id)"
        }
        return
    }

    $clauses = $Requirement.earsClauses
    $parts = [System.Collections.Generic.List[string]]::new()
    $qualifiers = [ordered]@{ feature = 'where'; state = 'while'; trigger = 'when'; unwantedCondition = 'if' }
    foreach ($key in $qualifiers.Keys) {
        if ($clauses.Contains($key)) { $parts.Add("$($qualifiers[$key]) $($clauses[$key])") }
    }
    $expected = "$($Requirement.system) shall $($clauses.response)."
    if ($clauses.Contains('unwantedCondition')) { $expected = "then $expected" }
    if ($parts.Count) {
        $prefix = $parts -join ', '
        $expected = $prefix.Substring(0, 1).ToUpperInvariant() + $prefix.Substring(1) + ', ' + $expected
    }
    if ($Requirement.statement -cne $expected) {
        throw "EARS statement and structured clauses disagree: $($Requirement.id). Expected: $expected"
    }
}

$requirementsFile = (Resolve-Path -LiteralPath $Path).ProviderPath
$json = Get-Content -LiteralPath $requirementsFile -Raw
if (-not (Test-Json -Json $json -ErrorAction SilentlyContinue)) { throw 'Invalid requirements JSON.' }
$document = ConvertFrom-Json -InputObject $json -AsHashtable
if ($document -isnot [System.Collections.IDictionary] -or -not $document.Contains('schemaVersion')) {
    throw 'Missing schemaVersion. Unversioned project-specific artifacts need their own contract or explicit migration.'
}
$version = $document.schemaVersion
$schema = switch -Exact ($version) {
    1 { 'requirements.schema.json' }
    2 { 'requirements-v2.schema.json' }
    default { throw "Unsupported requirements schemaVersion: $version" }
}
$schemaFile = Join-Path $PSScriptRoot "../schemas/$schema"
try {
    if (-not (Test-Json -Json $json -SchemaFile $schemaFile)) { throw 'Schema rejected the document.' }
} catch {
    throw "Requirements schema validation failed: $($_.Exception.Message)"
}
if ($version -eq 2 -and $document.illustrative -ne $Illustrative.IsPresent) {
    throw 'Illustrative mode must match the v2 document illustrative flag.'
}
if ($Illustrative -and ($RequireApprovedPolicy -or $EvidencePath)) {
    throw 'Illustrative artifacts cannot be used for a policy gate or evidence verification.'
}
if ($Illustrative -and $document.coveragePolicy.status -cne 'not-applicable') {
    throw 'Illustrative artifacts must use the not-applicable policy state.'
}

$ids = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$questions = @{}
foreach ($question in $document.openQuestions) {
    Add-Id $question.id
    $questions[$question.id] = $question
}
$blocking = @($document.openQuestions | Where-Object { $_.blocking })
if (($document.readiness -ceq 'ready' -and $blocking.Count) -or
    ($document.readiness -ceq 'needs-clarification' -and -not $blocking.Count)) {
    throw 'Readiness is inconsistent with blocking questions.'
}

$active = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$linked = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$hasCandidate = $false
foreach ($requirement in $document.requirements) {
    Add-Id $requirement.id
    [void]$active.Add($requirement.id)
    Test-EarsStatement $requirement
    foreach ($criterion in $requirement.acceptanceCriteria) { Add-Id $criterion.id }
    foreach ($questionId in $requirement.unresolvedQuestionIds) {
        if (-not $questions.ContainsKey($questionId)) { throw "Unresolved question reference: $questionId" }
        [void]$linked.Add($questionId)
    }
    $formal = $requirement.formalVerification
    if ($formal.applicability -ceq 'pending' -and
        -not @($requirement.unresolvedQuestionIds | Where-Object { $questions[$_].blocking }).Count) {
        throw "Pending formal applicability requires a referenced blocking question: $($requirement.id)"
    }
    if ($formal.applicability -ceq 'candidate') { $hasCandidate = $true }
    if ($version -eq 2) {
        foreach ($property in $formal.propertyIntent) { Add-Id $property.id }
    }
}
foreach ($question in $document.openQuestions) {
    if (-not $linked.Contains($question.id)) { throw "Unreferenced open question: $($question.id)" }
}
if ($version -eq 2) {
    foreach ($retired in $document.retiredRequirements) {
        Add-Id $retired.id
        foreach ($replacement in $retired.replacementIds) {
            if (-not $active.Contains($replacement)) { throw "Replacement is not an active requirement: $replacement" }
        }
    }
}

$policy = $document.coveragePolicy
if (-not $Illustrative -and $policy.status -ceq 'not-applicable' -and ($hasCandidate -or $RequireApprovedPolicy)) {
    throw 'A coverage policy is applicable to this handover.'
}
if (-not $Illustrative -and ($policy.status -cne 'not-applicable' -or $EvidencePath)) {
    if (-not $ProjectRoot) { throw 'Specify -ProjectRoot for applicable policy or evidence checks.' }
    $root = (Resolve-Path -LiteralPath $ProjectRoot).ProviderPath
}
if (-not $Illustrative -and $policy.status -cne 'not-applicable') {
    $policyFile = Get-ProjectFile $policy.path
    if (-not (Test-Path -LiteralPath $policyFile -PathType Leaf)) {
        if ($policy.status -cne 'missing' -or (Test-Path -LiteralPath $policyFile)) {
            throw 'The declared project-root coverage policy file does not exist.'
        }
    } else {
        if ($policy.status -ceq 'missing') { throw 'The coverage policy exists but is declared missing.' }
        if ($policy.sha256 -cne (Get-Sha256 $policyFile)) { throw 'Coverage policy SHA-256 mismatch.' }
        if (-not (Get-Module -ListAvailable -Name powershell-yaml)) {
            throw 'Coverage policy validation requires the powershell-yaml module.'
        }
        Import-Module powershell-yaml
        $yaml = ConvertFrom-Yaml -Yaml (Get-Content -LiteralPath $policyFile -Raw) -Ordered
        if ($yaml -isnot [System.Collections.IDictionary] -or -not $yaml.Contains('approval') -or
            $yaml.approval -isnot [System.Collections.IDictionary] -or -not $yaml.approval.Contains('status') -or
            $yaml.approval.status -isnot [string] -or $yaml.approval.status -cnotin @('approved', 'pending', 'unapproved')) {
            throw 'Invalid coverage policy approval.status. Expected approved, pending, or unapproved.'
        }
        $actual = if ($yaml.approval.status -ceq 'approved') { 'approved' } else { 'unapproved' }
        if ($policy.status -cne $actual) { throw 'Coverage policy approval status mismatch.' }
    }
    if ($policy.status -cne 'approved') {
        if ($RequireApprovedPolicy) { throw "Coverage policy gate requires approval: $($policy.status)." }
        Write-Warning "Coverage policy gate is pending: $($policy.status)."
    }
}

if ($RequireApprovedPolicy) {
    $null = & "$PSScriptRoot/../../verification-governance/scripts/Test-CoveragePolicy.ps1" -ProjectRoot $root -RequireApproved
}

if ($EvidencePath.Count) {
    . "$PSScriptRoot/../../verification-governance/scripts/Common.ps1"
}
foreach ($recordPath in $EvidencePath) {
    $recordJson = Get-Content -LiteralPath $recordPath -Raw
    Assert-UniqueJsonKeys $recordJson
    $record = $recordJson | ConvertFrom-Json -AsHashtable
    if ($record -isnot [System.Collections.IDictionary] -or -not $record.Contains('inputs') -or
        $record.inputs -isnot [System.Collections.IDictionary]) {
        throw 'Evidence must contain an inputs map of project-relative paths to SHA-256 hashes.'
    }
    $relative = [IO.Path]::GetRelativePath($root, $requirementsFile).Replace('\', '/')
    if ($relative -match '^(?:\.\./|\.\.$)' -or [IO.Path]::IsPathRooted($relative)) { throw 'Requirements input is outside the project root.' }
    if (-not $record.inputs.Contains($relative)) { throw 'Evidence omits the current requirements input.' }
    if ($policy.status -cin @('approved', 'unapproved') -and -not $record.inputs.Contains($policy.path)) {
        throw 'Evidence omits the applicable coverage policy input.'
    }
    Assert-UniqueArtifactPaths @($record.inputs.Keys)
    foreach ($inputPath in $record.inputs.Keys) {
        try { $actualHash = Get-Hash $root $inputPath }
        catch {
            $diagnostic = Get-GovernanceDiagnostic $_
            if ($diagnostic -and $diagnostic.code -ceq 'ARTIFACT_NOT_FOUND') {
                throw "Stale or unresolved evidence input: $inputPath"
            }
            throw
        }
        if ($record.inputs[$inputPath] -cne $actualHash) {
            Throw-GovernanceDiagnostic EVIDENCE_STALE "Stale or unresolved evidence input: $inputPath" $inputPath
        }
    }
}

[pscustomobject]@{
    SchemaVersion = $version
    Readiness = $document.readiness
    Requirements = $document.requirements.Count
    PolicyStatus = $policy.status
    EvidenceChecked = @($EvidencePath).Count
}
