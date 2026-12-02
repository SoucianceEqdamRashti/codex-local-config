#Requires -Version 7.4
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$validator = Join-Path $PSScriptRoot 'Test-Requirements.ps1'
$skill = Split-Path $PSScriptRoot
$project = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) "requirements-test-$([guid]::NewGuid())")
$artifact = Join-Path $project.FullName 'requirements.json'
$policyFile = Join-Path $project.FullName 'coverage-policy.yaml'
$evidence = Join-Path $project.FullName 'evidence.json'
$counter = 0

function Read-Artifact([string]$RelativePath) {
    Get-Content -Raw -LiteralPath (Join-Path $skill $RelativePath) | ConvertFrom-Json -AsHashtable
}

function Save-Json($Object, [string]$File) {
    $Object | ConvertTo-Json -Depth 50 | Set-Content -LiteralPath $File -Encoding utf8
}

function Confirm-Case([string]$Name, [scriptblock]$Run, [string]$ExpectedError = '') {
    $failure = $null
    try { & $Run | Out-Null } catch { $failure = $_ }
    if ($ExpectedError) {
        if (-not $failure -or $failure.Exception.Message -notlike "*$ExpectedError*") {
            throw "$Name expected '$ExpectedError' but got '$failure'."
        }
    } elseif ($failure) { throw $failure }
    $script:counter++
    Write-Output "PASS $Name"
}

function Confirm-Invalid([string]$Name, [string]$Fixture, [scriptblock]$Change, [string]$Error) {
    $doc = Read-Artifact $Fixture
    & $Change $doc
    Save-Json $doc $artifact
    $mode = $doc.illustrative
    Confirm-Case $Name { & $validator -Path $artifact -Illustrative:$mode } $Error
}

function Get-Sha([string]$File) {
    (Get-FileHash -LiteralPath $File).Hash.ToLowerInvariant()
}

try {
    if (-not (Get-Module -ListAvailable -Name powershell-yaml)) {
        throw 'Full validator tests require powershell-yaml for the policy cases.'
    }
    $auth = 'examples/authentication.json'
    $template = 'templates/requirements.json'
    Confirm-Case 'ValidDraftTemplate' { & $validator -Path (Join-Path $skill $template) }
    Confirm-Case 'ValidAuthenticationExample' { & $validator -Path (Join-Path $skill $auth) -Illustrative }
    Confirm-Case 'ValidTransactionalOutboxExample' {
        & $validator -Path (Join-Path $skill 'examples/transactional-outbox.json') -Illustrative
    }
    Confirm-Case 'IllustrativeExampleRequiresOptIn' {
        & $validator -Path (Join-Path $skill $auth)
    } 'Illustrative mode'

    $legacy = Read-Artifact $auth
    $legacy.schemaVersion = 1
    $legacy.Remove('illustrative')
    $legacy.Remove('retiredRequirements')
    foreach ($req in $legacy.requirements) {
        $req.Remove('earsClauses')
        $req.formalVerification.propertyIntent = @($req.formalVerification.propertyIntent | ForEach-Object { $_.statement })
    }
    Save-Json $legacy $artifact
    Confirm-Case 'VersionOneStillAccepted' { & $validator -Path $artifact -Illustrative }
    $legacy.requirements[0].pattern = 'event-driven'
    Save-Json $legacy $artifact
    Confirm-Case 'VersionOneRejectsWrongEarsPrefix' { & $validator -Path $artifact -Illustrative } 'EARS pattern mismatch'

    Confirm-Invalid 'SchemaRejectsMissingCriterionEvidence' $auth {
        param($d) $d.requirements[0].acceptanceCriteria[0].Remove('evidence')
    } 'schema validation failed'
    Confirm-Invalid 'SchemaRejectsExtraSinglePatternQualifier' $auth {
        param($d) $d.requirements[0].earsClauses.state = 'a request is active'
    } 'schema validation failed'
    Confirm-Invalid 'SchemaRejectsCombinedTriggerAndUnwantedCondition' 'examples/transactional-outbox.json' {
        param($d) $d.requirements[2].earsClauses.unwantedCondition = 'the broker fails'
    } 'schema validation failed'
    Confirm-Invalid 'RejectsEarsStatementClauseDrift' $auth {
        param($d) $d.requirements[0].earsClauses.response = 'return HTTP 200'
    } 'structured clauses disagree'
    Confirm-Invalid 'RejectsDuplicateRequirementId' $auth {
        param($d) $d.requirements[1].id = $d.requirements[0].id
    } 'Duplicate ID'
    Confirm-Invalid 'RejectsDuplicateCriterionId' $auth {
        param($d) $d.requirements[1].acceptanceCriteria[0].id = $d.requirements[0].acceptanceCriteria[0].id
    } 'Duplicate ID'
    Confirm-Invalid 'RejectsDuplicateQuestionId' $template {
        param($d) $d.openQuestions += $d.openQuestions[0]
    } 'Duplicate ID'
    Confirm-Invalid 'RejectsDuplicatePropertyId' $auth {
        param($d) $d.requirements[1].formalVerification.propertyIntent[0].id = $d.requirements[0].formalVerification.propertyIntent[0].id
    } 'Duplicate ID'
    Confirm-Invalid 'RejectsDanglingQuestionReference' $template {
        param($d) $d.requirements[0].unresolvedQuestionIds = @('FEATURE-MISSING')
    } 'Unresolved question reference'
    Confirm-Invalid 'RejectsUnreferencedQuestion' $auth {
        param($d) $d.openQuestions = @(@{ id = 'AUTH-Q1'; question = 'Which actor?'; impact = 'Changes scope'; blocking = $false })
    } 'Unreferenced open question'
    Confirm-Invalid 'RejectsReadyWithBlockingQuestion' $template {
        param($d) $d.readiness = 'ready'
    } 'schema validation failed'
    Confirm-Invalid 'RejectsNeedsClarificationWithoutBlocker' $template {
        param($d) $d.readiness = 'needs-clarification'; $d.openQuestions[0].blocking = $false
    } 'Readiness is inconsistent'
    Confirm-Invalid 'RejectsPendingModelWithoutLinkedBlocker' $template {
        param($d) $d.openQuestions[0].blocking = $false
    } 'requires a referenced blocking question'
    Confirm-Invalid 'RejectsCandidateWithoutPropertyIntent' $auth {
        param($d) $d.requirements[0].formalVerification.propertyIntent = @()
    } 'schema validation failed'
    Confirm-Invalid 'RejectsPropertyIntentForExcludedRequirement' $auth {
        param($d) $d.requirements[0].formalVerification.applicability = 'not-selected'
    } 'schema validation failed'
    Confirm-Invalid 'RejectsUnknownPropertyClassification' $auth {
        param($d) $d.requirements[0].formalVerification.propertyIntent[0].classification = 'unknown'
    } 'schema validation failed'
    Confirm-Invalid 'RejectsRetiredIdReuse' $auth {
        param($d) $d.retiredRequirements = @(@{ id = 'AUTH-DENIAL'; reason = 'Replaced'; replacementIds = @() })
    } 'Duplicate ID'
    Confirm-Invalid 'RejectsUnresolvedRetirementReplacement' $auth {
        param($d) $d.retiredRequirements = @(@{ id = 'AUTH-OLD'; reason = 'Replaced'; replacementIds = @('AUTH-OTHER') })
    } 'Replacement is not an active requirement'

    $doc = Read-Artifact $auth
    $doc.illustrative = $false
    Save-Json $doc $artifact
    Confirm-Case 'RejectsPolicyNotApplicableForRealCandidate' { & $validator -Path $artifact } 'A coverage policy is applicable'
    $doc.coveragePolicy.status = 'approved'
    $doc.coveragePolicy.sha256 = 'a' * 64
    Save-Json $doc $artifact
    Confirm-Case 'RejectsAbsentDeclaredPolicy' {
        & $validator -Path $artifact -ProjectRoot $project.FullName
    } 'coverage policy file does not exist'
    $doc.coveragePolicy.status = 'missing'
    $doc.coveragePolicy.sha256 = $null
    Save-Json $doc $artifact
    Confirm-Case 'HonestMissingPolicyIsPending' { & $validator -Path $artifact -ProjectRoot $project.FullName -WarningAction SilentlyContinue }
    Confirm-Case 'GateRejectsMissingPolicy' {
        & $validator -Path $artifact -ProjectRoot $project.FullName -RequireApprovedPolicy
    } 'gate requires approval'

    "approval:$([Environment]::NewLine)  status: pending" | Set-Content -LiteralPath $policyFile
    $doc.coveragePolicy.status = 'approved'
    $doc.coveragePolicy.sha256 = Get-Sha $policyFile
    Save-Json $doc $artifact
    Confirm-Case 'RejectsIncorrectPolicyApprovalClaim' {
        & $validator -Path $artifact -ProjectRoot $project.FullName
    } 'approval status mismatch'
    $doc.coveragePolicy.status = 'unapproved'
    Save-Json $doc $artifact
    Confirm-Case 'UnapprovedPolicyKeepsGatePending' {
        & $validator -Path $artifact -ProjectRoot $project.FullName -WarningAction SilentlyContinue
    }
    Confirm-Case 'GateRejectsUnapprovedPolicy' {
        & $validator -Path $artifact -ProjectRoot $project.FullName -RequireApprovedPolicy
    } 'gate requires approval'
    $policyTemplate = Get-Content "$PSScriptRoot/../../verification-governance/templates/coverage-policy.yaml" -Raw
    $policyTemplate.Replace('status: pending', 'status: approved').Replace('approvedBy: null', 'approvedBy: fixture') |
        Set-Content -LiteralPath $policyFile
    $doc.coveragePolicy.status = 'approved'
    Save-Json $doc $artifact
    Confirm-Case 'RejectsStalePolicyHash' {
        & $validator -Path $artifact -ProjectRoot $project.FullName
    } 'SHA-256 mismatch'
    $doc.coveragePolicy.sha256 = Get-Sha $policyFile
    $doc.retiredRequirements = @(@{ id = 'AUTH-OLD'; reason = 'Superseded'; replacementIds = @('AUTH-ADMISSION') })
    Save-Json $doc $artifact
    $inputs = @{ 'requirements.json' = Get-Sha $artifact; 'coverage-policy.yaml' = Get-Sha $policyFile }
    Save-Json @{ inputs = $inputs } $evidence
    Confirm-Case 'AcceptsApprovedPolicyAndCurrentEvidence' {
        $result = & $validator -Path $artifact -ProjectRoot $project.FullName -RequireApprovedPolicy -EvidencePath $evidence
        if ($result.EvidenceChecked -ne 1 -or $result.PolicyStatus -ne 'approved') { throw 'Unexpected validation summary.' }
    }
    $doc.title = 'Revised authentication requirements'
    Save-Json $doc $artifact
    Confirm-Case 'RejectsStaleRequirementsEvidence' {
        & $validator -Path $artifact -ProjectRoot $project.FullName -EvidencePath $evidence
    } 'Stale or unresolved evidence input: requirements.json'
    $inputs['requirements.json'] = Get-Sha $artifact
    $inputs['missing.json'] = '0' * 64
    Save-Json @{ inputs = $inputs } $evidence
    Confirm-Case 'RejectsUnresolvedEvidenceInput' {
        & $validator -Path $artifact -ProjectRoot $project.FullName -EvidencePath $evidence
    } 'Stale or unresolved evidence input: missing.json'
    Write-Output "$counter validator cases passed."
} finally {
    $temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    $resolved = (Resolve-Path -LiteralPath $project.FullName).ProviderPath
    if ((Split-Path $resolved) -eq $temp.TrimEnd('\', '/') -and (Split-Path $resolved -Leaf) -like 'requirements-test-*') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
