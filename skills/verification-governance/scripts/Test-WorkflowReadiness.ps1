#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [ValidateSet('requirements','handover','formal','model-mutation','test-design','replay','implementation')]
    [string[]]$Phases = @('requirements','handover'),
    [string]$FeatureId,
    [string[]]$EvidencePaths = @(),
    [string[]]$AgentRoles = @(),
    [string[]]$Tools = @(),
    [hashtable]$MinimumToolVersions = @{},
    [switch]$ProbeDocker,
    [string]$AgentRoot = (Join-Path $PSScriptRoot '../../../agents'),
    [switch]$AsJson
)
. "$PSScriptRoot/Common.ps1"
$findings = [Collections.Generic.List[object]]::new()
function Add-Finding($Id,$Status,$Affected,$Detail) {
    $findings.Add([ordered]@{ id=$Id; status=$Status; phases=@($Affected); detail=$Detail })
}
$root = (Resolve-Path -LiteralPath $ProjectRoot).Path
$scripts = @{
    requirements='requirements-engineering/scripts/Test-Requirements.ps1'
    handover='verification-governance/scripts/Test-AgentHandover.ps1'
    formal='literate-specification/scripts/Test-LiterateModel.ps1'
    'model-mutation'='model-mutation-testing/scripts/Invoke-ModelMutation.ps1'
    'test-design'='model-based-test-design/scripts/Measure-TestDesign.ps1'
    replay='model-trace-replay/scripts/Test-Replay.ps1'
    implementation='dotnet-test/skills/code-testing/scripts/Test-ObligationMapping.ps1'
}
foreach ($phase in $Phases | Sort-Object -Unique) {
    if (!(Test-Path -LiteralPath (Join-Path "$PSScriptRoot/../.." $scripts[$phase]) -PathType Leaf)) {
        Add-Finding "missing-$phase" blocked $phase "Missing $($scripts[$phase])"
    }
}
$policy = $null
try {
    $policy = Read-Policy $root
    if ($policy.approval.status -cne 'approved') { Add-Finding policy-approval pending $Phases 'Compatible policy requires approval.' }
} catch {
    $diagnostic = Get-GovernanceDiagnostic $_
    $id = if ($diagnostic -and $diagnostic.code -ceq 'POLICY_VERSION_UNSUPPORTED') {'policy-version'} else {'policy-input'}
    Add-Finding $id blocked $Phases $_.Exception.Message
    if ($diagnostic) { $findings[$findings.Count - 1].diagnostic = $diagnostic }
}
if ($FeatureId) {
    try {
        $current = & "$PSScriptRoot/Resolve-FeatureContext.ps1" -ProjectRoot $root -FeatureId $FeatureId | ConvertFrom-Json
        Add-Finding feature-context passed $Phases "Resolved $($current.featureId)."
    } catch { Add-Finding feature-context blocked $Phases $_.Exception.Message }
}
foreach ($path in $EvidencePaths | Sort-Object -Unique) {
    try {
        $record = Read-Record (Resolve-Artifact $root $path) 'verification-evidence.schema.json'
        Assert-Hashes $record.inputs $root @('coverage-policy.yaml')
        Add-Finding "evidence/$path" passed $Phases 'Schema and declared input hashes checked.'
    } catch { Add-Finding "evidence/$path" blocked $Phases $_.Exception.Message }
}
foreach ($agentRole in $AgentRoles | Sort-Object -Unique) {
    if ($agentRole -cnotmatch '^[a-z][a-z0-9-]*$') { throw "Invalid agent role: $agentRole" }
    if (Test-Path -LiteralPath (Join-Path $AgentRoot "$agentRole.toml") -PathType Leaf) {
        Add-Finding "agent/$agentRole" observed $Phases 'Configuration found. Runtime registration and invocation require independent confirmation.'
    } else { Add-Finding "agent/$agentRole" blocked $Phases 'Configuration missing.' }
}
foreach ($tool in @(@($Tools) + @($MinimumToolVersions.Keys)) | Sort-Object -Unique) {
    $command = Get-Command $tool -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (!$command) { Add-Finding "tool/$tool" blocked $Phases 'Required executable unavailable.'; continue }
    if (!$MinimumToolVersions.ContainsKey($tool)) {
        Add-Finding "tool/$tool" observed $Phases "Found $($command.Source). Version was not probed."
        continue
    }
    try {
        $argument = if ($tool -eq 'java') {'-version'} else {'--version'}
        $observed = (& $command.Source $argument 2>&1) -join ' '
        if ($LASTEXITCODE -ne 0 -or $observed -notmatch '(?<![\d.])\d+\.\d+(?:\.\d+){0,2}') { throw "Unrecognized CLI version: $observed" }
        $minimum = [version]$MinimumToolVersions[$tool]
        if ([version]$Matches[0] -lt $minimum) { throw "Version $($Matches[0]) is below $minimum" }
        Add-Finding "tool/$tool" passed $Phases "Version $($Matches[0]) meets $minimum."
    } catch { Add-Finding "tool/$tool" blocked $Phases $_.Exception.Message }
}
if ($ProbeDocker) {
    try {
        $server = & docker info --format '{{.OSType}} {{.ServerVersion}}' 2>&1
        if ($LASTEXITCODE -ne 0 -or "$server" -notlike 'linux *') { throw 'Linux Docker engine unavailable.' }
        Add-Finding docker observed implementation "Engine $server. Database readiness requires a real integration probe."
    } catch { Add-Finding docker blocked implementation $_.Exception.Message }
}
$statuses = @($findings | ForEach-Object status)
$result = [ordered]@{
    schemaVersion=1
    status=if ($statuses -contains 'blocked') {'blocked'} elseif ($statuses -contains 'pending') {'pending'} else {'ready'}
    phases=@($Phases | Sort-Object -Unique)
    findings=$findings.ToArray()
    policySha256=if ($policy) { Get-Hash $root 'coverage-policy.yaml' } else {$null}
}
if ($AsJson) { ConvertTo-Json -InputObject $result -Depth 16 } else { [pscustomobject]$result }
