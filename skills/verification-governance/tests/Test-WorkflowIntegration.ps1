#requires -Version 7.4
param([string]$SkillsRoot = (Join-Path $PSScriptRoot '../..'))
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$governance = Join-Path $SkillsRoot 'verification-governance'
$scripts = Join-Path $governance 'scripts'
$requirementsValidator = Join-Path $SkillsRoot 'requirements-engineering/scripts/Test-Requirements.ps1'
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$root = Join-Path $temp "workflow-integration-$([guid]::NewGuid().ToString('N'))"
$null = New-Item -ItemType Directory -Path $root
$checks = [Collections.Generic.List[string]]::new()

function Write-Record($path, $value) {
    $target = Join-Path $root $path
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force
    [IO.File]::WriteAllText($target, (ConvertTo-Json -InputObject $value -Depth 100) + "`n")
}
function Read-Fixture($path) { Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable }
function Get-Hashes([string[]]$paths) {
    & "$scripts/Get-ArtifactHashes.ps1" -ProjectRoot $root -Paths $paths | ConvertFrom-Json -AsHashtable
}
function Confirm-Case([string]$name,[scriptblock]$body,[string]$diagnostic) {
    try { & $body | Out-Null }
    catch {
        if (!$diagnostic -or $_.Exception.Message -notlike "*$diagnostic*") { throw }
        $checks.Add($name)
        return
    }
    if ($diagnostic) { throw "Expected $name to fail with $diagnostic" }
    $checks.Add($name)
}
function New-Requirement([string]$id,[string]$event,[string]$response) {
    $r = (Read-Fixture "$SkillsRoot/requirements-engineering/templates/requirements.json").requirements[0]
    $r.id = $id
    $r.system = 'Fixture API'
    $r.statement = "When $event, Fixture API shall $response."
    $r.preconditions = @($event)
    $r.observableOutcomes = @($response)
    $r.earsClauses = @{trigger=$event;response=$response}
    $r.acceptanceCriteria = @(@{id="$id-AC1";given=@('A configured fixture');when=$event;then=$response;evidence='Observed fixture output'})
    $r.risk = @{level='medium';rationale='Fixture behavior'}
    $r.formalVerification = @{applicability='not-selected';drivers=@();rationale='Small deterministic fixture';propertyIntent=@()}
    $r.unresolvedQuestionIds = @()
    return $r
}
function New-Requirements($items) {
    $record = Read-Fixture "$SkillsRoot/requirements-engineering/templates/requirements.json"
    $record.title = 'Workflow integration fixture'
    $record.readiness = 'ready'
    $record.coveragePolicy = @{path='coverage-policy.yaml';status='approved';sha256=(Get-Hashes 'coverage-policy.yaml')['coverage-policy.yaml']}
    $record.sourceRefs = @('Fixture decision')
    $record.requirements = @($items)
    $record.openQuestions = @()
    return $record
}
function Resolve-Context {
    & "$scripts/Resolve-FeatureContext.ps1" -ProjectRoot $root -FeatureId 'ORDER-01' -WriteArtifacts | ConvertFrom-Json -AsHashtable
}
try {
    $policy = (Get-Content -LiteralPath "$governance/templates/coverage-policy.yaml" -Raw).
        Replace('status: pending','status: approved').Replace('approvedBy: null','approvedBy: integration-fixture')
    [IO.File]::WriteAllText((Join-Path $root 'coverage-policy.yaml'), $policy)
    $authDir = 'engineering/features/AUTH-01-fixture'
    $consumerDir = 'engineering/features/ORDER-01-fixture'
    Write-Record 'engineering/feature-index.json' @{schemaVersion=1;features=@{'AUTH-01'="$authDir/feature.json";'ORDER-01'="$consumerDir/feature.json"}}
    $auth = @{featureId='AUTH-01';name='Authentication fixture';dependencies=@();status='implemented';sharedRequirements=@();sharedArtifacts=@();requirements='requirements.json'}
    $consumer = @{featureId='ORDER-01';name='Order fixture';dependencies=@('AUTH-01');status='in-progress';sharedRequirements=@();sharedArtifacts=@();requirements='requirements.json';architecture='architecture.md'}
    $scope = @{requirementId='AUTH-01-OPERATION';scope='owner';rationale='Shared maintenance evidence belongs to the owner.'}
    $auth.requirementScopes = @($scope)
    $consumer.inheritedRequirementScopes = @(
        @{requirementId='AUTH-01-DECISION';scope='consumer';rationale='The consumer verifies its middleware boundary.'}, $scope
    )
    Write-Record "$authDir/feature.json" $auth
    Write-Record "$consumerDir/feature.json" $consumer
    [IO.File]::WriteAllText((Join-Path $root "$consumerDir/architecture.md"), "# Fixture architecture`n")
    $security = New-Requirement 'AUTH-01-DECISION' 'a request lacks credentials' 'reject the request'
    $security.risk = @{level='critical';rationale='Controls credentials'}
    Write-Record "$authDir/requirements.json" (New-Requirements @($security,(New-Requirement 'AUTH-01-OPERATION' 'a maintenance check runs' 'report its result')))
    Write-Record "$consumerDir/requirements.json" (New-Requirements @(New-Requirement 'ORDER-01-QUERY' 'a request is authorized' 'return the order'))

    Confirm-Case 'Approved and compatible fixture passes readiness' {
        $ready = & "$scripts/Test-WorkflowReadiness.ps1" -ProjectRoot $root -FeatureId 'ORDER-01'
        if ($ready.status -ne 'ready') { throw ('Unexpected readiness ' + ($ready | ConvertTo-Json -Depth 10)) }
    }
    Confirm-Case 'Missing executable is a distinct readiness blocker' {
        $ready = & "$scripts/Test-WorkflowReadiness.ps1" -ProjectRoot $root -Tools 'unavailable-integration-fixture-command'
        if ($ready.status -ne 'blocked' -or 'tool/unavailable-integration-fixture-command' -notin $ready.findings.id) { throw 'Expected tooling blocker' }
    }

    $context = Resolve-Context
    $view = $context.requirementsPath
    $contextPath = $view -replace 'requirements\.json$','feature-context.json'
    $contextInputs = Get-Hashes (@($context.inputs.Keys) + @($view,$contextPath))
    Confirm-Case 'Effective requirements and pinned feature context validate' {
        & "$scripts/Test-FeatureContext.ps1" -ProjectRoot $root -RequirementsPath $view -Inputs $contextInputs
        $result = & $requirementsValidator -ProjectRoot $root -Path (Join-Path $root $view) -RequireApprovedPolicy
        if ($result.Requirements -ne 3) { throw 'Missing effective requirements' }
        $result | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $root 'requirements-validation.log') -Encoding utf8
    }

    $evidencePath = 'fixture-evidence.json'
    $evidence = Read-Fixture "$governance/templates/verification-evidence.json"
    $evidence.producer = 'integration-fixture'
    $evidence.phase = 'requirements'
    $evidence.inputs = Get-Hashes (@($contextInputs.Keys) + @('requirements-validation.log'))
    $evidence.status = 'passed'
    $evidence.toolVersions = @{PowerShell=[string]$PSVersionTable.PSVersion}
    $evidence.commands = @(@{command='Test-Requirements.ps1 -RequireApprovedPolicy';exitCode=0;logPath='requirements-validation.log'})
    $evidence.gates = @(
        @{id='AUTH-01-DECISION';status='passed';reason='Fixture acceptance gate assertion'},
        @{id='ORDER-01-QUERY';status='passed';reason='Fixture acceptance gate assertion'}
    )
    Write-Record $evidencePath $evidence
    $acceptanceInput = @{'AUTH-01-DECISION'=$evidencePath;'ORDER-01-QUERY'=$evidencePath}
    Confirm-Case 'Local scope passes while owner and release scopes remain pending' {
        $result = & "$scripts/Measure-ScopedAcceptance.ps1" -ProjectRoot $root -RequirementsPath $view -ContextInputs $contextInputs -EvidenceByRequirement $acceptanceInput
        if ($result.featureRequirementsAcceptance -ne 'passed' -or $result.dependencyRequirementsAcceptance -ne 'pending' -or $result.releaseRequirementsAcceptance -ne 'pending') {
            throw ('Unexpected acceptance ' + ($result | ConvertTo-Json -Depth 10))
        }
    }

    $reuse = @{
        ProjectRoot=$root
        EvidencePath=$evidencePath
        ScopeArtifact="$consumerDir/architecture.md"
        ExpectedPhase='requirements'
        RequiredInputs=@("$consumerDir/requirements.json")
        RequiredGates=@('ORDER-01-QUERY')
        ExpectedToolVersions=@{PowerShell=[string]$PSVersionTable.PSVersion}
    }
    Confirm-Case 'Evidence may be reused with matching scope, gates, bytes and versions' {
        $result = & "$scripts/Test-EvidenceReuse.ps1" @reuse
        if ($result.status -ne 'eligible' -or $result.evidencePath -cne $evidencePath) { throw 'Expected eligible evidence by reference' }
    }
    Confirm-Case 'Evidence from the wrong phase cannot be reused' {
        $incompatible = $reuse.Clone()
        $incompatible.ExpectedPhase = 'implementation'
        & "$scripts/Test-EvidenceReuse.ps1" @incompatible
    } 'Evidence phase differs'
    Confirm-Case 'Evidence with the wrong tool version cannot be reused' {
        $incompatible = $reuse.Clone()
        $incompatible.ExpectedToolVersions = @{PowerShell='0.0.0'}
        & "$scripts/Test-EvidenceReuse.ps1" @incompatible
    } 'Reuse tool version differs'
    Confirm-Case 'Evidence missing an applicable gate cannot be reused' {
        $incompatible = $reuse.Clone()
        $incompatible.RequiredGates = @('AUTH-01-OPERATION')
        & "$scripts/Test-EvidenceReuse.ps1" @incompatible
    } 'Reuse evidence lacks passing gate'

    $handoverPath = Join-Path $root 'architecture-handover.json'
    $handover = Read-Fixture "$governance/templates/agent-handover.json"
    $handover.producer = 'integration-fixture'
    $handover.phase = 'architecture'
    $handover.consumer = 'formal-modeler'
    $handover.status = 'ready'
    $handover.inputs = Get-Hashes (@($contextInputs.Keys) + @($evidencePath))
    $handover.outputs = Get-Hashes "$consumerDir/architecture.md"
    $handover.evidencePaths = @($evidencePath)
    Write-Record 'architecture-handover.json' $handover
    Confirm-Case 'Approved handover establishes official readiness' {
        & "$scripts/Test-AgentHandover.ps1" -ProjectRoot $root -Path $handoverPath -RequireReady
    }
    Confirm-Case 'Structural mode does not establish official readiness' {
        $result = & "$scripts/Test-AgentHandover.ps1" -ProjectRoot $root -Path $handoverPath -StructureOnly
        if ($result.OfficialPolicyAcceptance -ne 'unassessed') { throw 'Expected unassessed official status' }
        try {
            & "$scripts/Test-AgentHandover.ps1" -ProjectRoot $root -Path $handoverPath -StructureOnly -RequireReady
        } catch { if ($_.Exception.Message -like '*cannot establish official readiness*') { return }; throw }
        throw 'Structural mode accepted -RequireReady'
    }

    Add-Content -LiteralPath (Join-Path $root 'requirements-validation.log') -Value 'changed'
    Confirm-Case 'Official handover rejects stale child evidence' {
        & "$scripts/Test-AgentHandover.ps1" -ProjectRoot $root -Path $handoverPath -RequireReady
    } 'Stale artifact: requirements-validation.log'

    Confirm-Case 'Stale evidence cannot be reused' {
        & "$scripts/Test-EvidenceReuse.ps1" @reuse
    } 'Stale artifact: requirements-validation.log'

    $consumer.inheritedRequirementScopes = @($scope)
    Write-Record "$consumerDir/feature.json" $consumer
    Confirm-Case 'Cannot omit an inherited mandatory security requirement' { Resolve-Context } 'AUTH-01-DECISION'

    [IO.File]::WriteAllText((Join-Path $root 'coverage-policy.yaml'), $policy.Replace('status: approved','status: pending'))
    $handover.inputs = Get-Hashes @('coverage-policy.yaml',"$consumerDir/architecture.md")
    $handover.evidencePaths = @()
    Write-Record 'architecture-handover.json' $handover
    Confirm-Case 'Current unapproved artifacts pass structural validation only' {
        $result = & "$scripts/Test-AgentHandover.ps1" -ProjectRoot $root -Path $handoverPath -StructureOnly
        if ($result.OfficialPolicyAcceptance -ne 'unassessed') { throw 'Structural check made an official claim' }
    }
    Confirm-Case 'Unapproved policy cannot establish official handover' {
        & "$scripts/Test-AgentHandover.ps1" -ProjectRoot $root -Path $handoverPath -RequireReady
    } 'unapproved handover'

    [pscustomobject]@{Passed=$checks.Count;Checks=$checks.ToArray()}
} finally {
    $target = [IO.Path]::GetFullPath($root)
    if ([IO.Path]::GetDirectoryName($target) -eq $temp.TrimEnd([IO.Path]::DirectorySeparatorChar) -and
        [IO.Path]::GetFileName($target) -match '^workflow-integration-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $target -Recurse -Force
    }
}
