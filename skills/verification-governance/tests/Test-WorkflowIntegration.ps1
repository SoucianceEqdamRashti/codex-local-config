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
    $systemScope = @{requirementId='AUTH-01-TRACE';scope='system';rationale='Hosted retention belongs to system release.'}
    $auth.requirementScopes = @($scope,$systemScope)
    $consumer.inheritedRequirementScopes = @(
        @{requirementId='AUTH-01-DECISION';scope='consumer';rationale='The consumer verifies its middleware boundary.'}, $scope, $systemScope
    )
    Write-Record "$authDir/feature.json" $auth
    Write-Record "$consumerDir/feature.json" $consumer
    [IO.File]::WriteAllText((Join-Path $root "$consumerDir/architecture.md"), "# Fixture architecture`n")
    $security = New-Requirement 'AUTH-01-DECISION' 'a request lacks credentials' 'reject the request'
    $security.risk = @{level='critical';rationale='Controls credentials'}
    Write-Record "$authDir/requirements.json" (New-Requirements @($security,
        (New-Requirement 'AUTH-01-OPERATION' 'a maintenance check runs' 'report its result'),
        (New-Requirement 'AUTH-01-TRACE' 'the deployment emits a trace' 'retain the trace')))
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
        if ($result.Requirements -ne 4) { throw 'Missing effective requirements' }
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
    Confirm-Case 'Local scope passes while owner, system and release scopes remain pending' {
        $result = & "$scripts/Measure-ScopedAcceptance.ps1" -ProjectRoot $root -RequirementsPath $view -ContextInputs $contextInputs -EvidenceByRequirement $acceptanceInput
        if ($result.featureRequirementsAcceptance -ne 'passed' -or $result.dependencyRequirementsAcceptance -ne 'pending' -or
            'systemRequirementsAcceptance' -cnotin $result.PSObject.Properties.Name -or
            $result.systemRequirementsAcceptance -ne 'pending' -or $result.releaseRequirementsAcceptance -ne 'pending') {
            throw ('Unexpected acceptance ' + ($result | ConvertTo-Json -Depth 10))
        }
    }

    $definition = Get-Content -LiteralPath (Join-Path $root $view) -Raw | ConvertFrom-Json -AsHashtable
    $designPlan = 'obligation-plan.json'
    $mappingPath = 'obligation-map.json'
    $designInputs = $contextInputs
    $targets = foreach ($requirement in $definition.requirements) {
        @{id=$requirement.id; kind='requirement'; requirements=@($requirement.id); source=$view}
        @{id=$requirement.acceptanceCriteria[0].id; kind='acceptance'; requirements=@($requirement.id); source=$view}
    }
    $designCases = foreach ($requirement in $definition.requirements) {
        @{kind='deterministic-case'; record=@{
            schemaVersion=1; id="TEST-$($requirement.id)"; requirements=@($requirement.id)
            targets=@($requirement.id,$requirement.acceptanceCriteria[0].id); risk=$requirement.risk.level
            rationale='Fixture response'; arrange=@('Configure the fixture.'); act=@('Observe its execution.')
            assert=@('Compare observed and required results.'); oracleSource=$view
        }}
    }
    $mutation = (Read-Fixture "$SkillsRoot/model-based-test-design/templates/mutation-obligation.json")
    $mutation.id = 'MUT-ORDER-01-QUERY'
    $mutation.requirements = $mutation.targets = @('ORDER-01-QUERY')
    $mutation.detectionObligations = @('TEST-ORDER-01-QUERY')
    $mutation.mutation = 'Replace the authorized response'
    $designCases += @{kind='mutation-obligation';record=$mutation}
    $plan = @{
        schemaVersion=1; illustrative=$false; requirementsPath=$view; architecturePaths=@("$consumerDir/architecture.md")
        inputs=$designInputs; modelInputs=@(); targets=@($targets); domains=@(); obligations=@($designCases)
        emptyMetrics=@{
            invariantObligationCoverage='Fixture has no formal invariants.'
            identifiedBoundaryCoverage='Fixture has no boundary target.'
            requiredTransitionCoverage='Fixture has no state transition.'
            feasibleCombinatorialCoverage='Fixture has no factor domain.'
            counterexampleCoverage='Fixture has no counterexample.'
        }
        improvementIteration=0
    }
    Write-Record $designPlan $plan
    $localRows = foreach ($id in 'AUTH-01-DECISION','ORDER-01-QUERY') {
        @{id="TEST-$id"; requirementIds=@($id); invariantIds=@(); className='WorkflowFixture'; method=$id.Replace('-','_')}
    }
    $map = @{schemaVersion=1; fixture=$false; obligations=@($localRows)}
    Write-Record $mappingPath $map
    $mappingScript = "$SkillsRoot/dotnet-test/skills/code-testing/scripts/Test-ObligationMapping.ps1"
    $mappingArguments = @{ProjectRoot=$root;Plan=$designPlan;Mapping=$mappingPath}
    $inventory = & $mappingScript @mappingArguments
    Confirm-Case 'Mixed scopes retain distinct populations and inherited consumer traceability' {
        if ($inventory.RequiredIds.Count -ne 2 -or $inventory.RequiredIdsByScope.owner -cnotcontains 'TEST-AUTH-01-OPERATION' -or
            $inventory.RequiredIdsByScope.system -cnotcontains 'TEST-AUTH-01-TRACE') { throw 'Incorrect scoped population' }
        if (($inventory.Obligations | Where-Object id -CEQ 'TEST-AUTH-01-DECISION').requirements.classification -cne 'inherited-consumer' -or
            ($inventory.Obligations | Where-Object id -CEQ 'TEST-ORDER-01-QUERY').requirements.classification -cne 'feature-local') {
            throw 'Lost requirement ownership traceability'
        }
    }
    try {
        $map.obligations = @($localRows[0])
        Write-Record $mappingPath $map
        Confirm-Case 'Absent consumer mapping remains an error' { & $mappingScript @mappingArguments } 'Missing executable obligations: TEST-ORDER-01-QUERY'
        $map.obligations = @($localRows) + @(@{id='TEST-AUTH-01-TRACE';requirementIds=@('AUTH-01-TRACE');invariantIds=@();className='WorkflowFixture';method='ScopeOverride'})
        Write-Record $mappingPath $map
        Confirm-Case 'Local mapping cannot reclassify system execution' { & $mappingScript @mappingArguments } 'Non-consumer obligation cannot be claimed'
    } finally {
        $map.obligations = @($localRows)
        Write-Record $mappingPath $map
    }
    $scopeResolver = "$scripts/Resolve-ObligationScopes.ps1"
    Confirm-Case 'Unknown requirement ownership fails closed' {
        & $scopeResolver -ProjectRoot $root -RequirementsPath $view -Inputs $contextInputs -Obligations @(@{id='UNKNOWN';requirementIds=@('INVALID-REQ')})
    } 'Unknown requirement owner'
    Confirm-Case 'Conflicting scopes require separate obligations' {
        & $scopeResolver -ProjectRoot $root -RequirementsPath $view -Inputs $contextInputs -Obligations @(
            @{id='MIXED';requirementIds=@('AUTH-01-OPERATION','AUTH-01-TRACE')}
        )
    } 'Conflicting acceptance scopes'
    Confirm-Case 'Cannot drop feature context by selecting the authoritative local file' {
        & $scopeResolver -ProjectRoot $root -RequirementsPath "$consumerDir/requirements.json" -Inputs @{} -Obligations @(
            @{id='BYPASS';requirementIds=@('ORDER-01-QUERY')}
        )
    } 'must use its authoritative resolved requirements'
    Confirm-Case 'An indexed feature plan cannot use a contextless copy of requirements' {
        & $scopeResolver -ProjectRoot $root -PlanPath "$consumerDir/copied-plan.json" -RequirementsPath 'requirements.json' -Inputs @{} -Obligations @(
            @{id='BYPASS';requirementIds=@('ORDER-01-QUERY')}
        )
    } 'must use its authoritative resolved requirements'
    $currentInputs = Get-Hashes (@($inventory.Inputs.Keys) + @('requirements-validation.log'))
    function Save-ScopedEvidence($path,$scope,$authority,[string[]]$ids) {
        $record = $evidence.Clone()
        $record.inputs = $currentInputs.Clone()
        if ($scope -cne 'consumer') { $record.inputs.Remove($mappingPath) }
        $record.responsibility = @{scope=$scope;featureId=$authority}
        $record.gates = @(foreach ($id in $ids) { @{id=$id;status='passed';reason='Executed fixture verification'} })
        Write-Record $path $record
    }
    Save-ScopedEvidence 'consumer-evidence.json' 'consumer' 'ORDER-01' @('TEST-AUTH-01-DECISION','TEST-ORDER-01-QUERY','TEST-AUTH-01-TRACE')
    Save-ScopedEvidence 'owner-evidence.json' 'owner' 'AUTH-01' @('AUTH-01-OPERATION','TEST-AUTH-01-OPERATION')
    Save-ScopedEvidence 'system-evidence.json' 'system' 'ORDER-01' @('AUTH-01-TRACE','TEST-AUTH-01-TRACE')
    $scopedArguments = @{
        ProjectRoot=$root;RequirementsPath=$view;ContextInputs=$contextInputs;EvidenceByRequirement=$acceptanceInput.Clone()
        ObligationPlan=$designPlan;ObligationMapping=$mappingPath;EvidenceByObligation=@{
            'TEST-AUTH-01-DECISION'='consumer-evidence.json';'TEST-ORDER-01-QUERY'='consumer-evidence.json'
        }
    }
    Confirm-Case 'Consumer execution can reach 100 percent while missing owner and system execution keep release pending' {
        $result = & "$scripts/Measure-ScopedAcceptance.ps1" @scopedArguments
        $coverage = $result.executedObligationCoverageByScope
        if ($coverage.consumer.percent -ne 100 -or $coverage.owner.required -ne 1 -or
            $coverage.system.required -ne 1 -or $coverage.owner.percent -ne 0 -or $coverage.system.percent -ne 0 -or
            $result.featureAcceptance -ne 'passed' -or $result.ownerAcceptance -ne 'pending' -or
            $result.systemAcceptance -ne 'pending' -or $result.releaseAcceptance -ne 'pending') {
            throw 'Missing owner or system execution did not gate release independently'
        }
    }
    $scopedArguments.EvidenceByRequirement['AUTH-01-OPERATION'] = 'owner-evidence.json'
    $scopedArguments.EvidenceByRequirement['AUTH-01-TRACE'] = 'system-evidence.json'
    $scopedArguments.EvidenceByObligation['TEST-AUTH-01-OPERATION'] = 'owner-evidence.json'
    $scopedArguments.EvidenceByObligation['TEST-AUTH-01-TRACE'] = 'consumer-evidence.json'
    Confirm-Case 'Consumer execution cannot satisfy a system obligation with the same gate ID' {
        $result = & "$scripts/Measure-ScopedAcceptance.ps1" @scopedArguments
        if ($result.ownerAcceptance -ne 'passed' -or $result.systemAcceptance -ne 'blocked' -or $result.releaseAcceptance -ne 'blocked') {
            throw 'Incompatible responsibility was admitted'
        }
    }
    $scopedArguments.EvidenceByObligation['TEST-AUTH-01-TRACE'] = 'system-evidence.json'
    Confirm-Case 'Release requires every mandatory scope at full coverage' {
        $result = & "$scripts/Measure-ScopedAcceptance.ps1" @scopedArguments
        if ($result.releaseAcceptance -ne 'passed' -or $result.systemAcceptance -ne 'passed' -or $result.ownerAcceptance -ne 'passed') {
            throw 'Complete current scoped evidence failed release composition'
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

    $consumer.inheritedRequirementScopes = @($scope,$systemScope)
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
