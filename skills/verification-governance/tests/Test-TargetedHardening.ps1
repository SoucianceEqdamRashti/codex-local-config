#requires -Version 7.4
param([Parameter(Mandatory)][string]$FixtureProjectRoot,[switch]$AsJson)
$ErrorActionPreference='Stop'
$root=(Resolve-Path $FixtureProjectRoot).Path
$skills=Join-Path $PSScriptRoot '../..'
$code="$skills/dotnet-test/skills/code-testing"
$cases=[ordered]@{
  artifactAndDiagnostic=@("$PSScriptRoot/Test-ArtifactDiagnostics.ps1",@{})
  ownershipImpact=@("$PSScriptRoot/Test-FeatureImpact.ps1",@{FixtureProjectRoot=$root})
  legacyAndCurrentContext=@("$PSScriptRoot/Test-FeatureContextRegression.ps1",@{FixtureProjectRoot=$root})
  officialGovernance=@("$PSScriptRoot/Test-WorkflowIntegration.ps1",@{})
  nativeMutation=@("$code/tests/Test-StrykerMutation.ps1",@{})
  unifiedMutation=@("$code/tests/Test-SupplementalMutation.ps1",@{})
}
$results=foreach($key in $cases.Keys) {
  $path=$cases[$key][0]
  $parameters=$cases[$key][1]
  $watch=[Diagnostics.Stopwatch]::StartNew()
  $output=& $path @parameters | Out-String
  $watch.Stop()
  [ordered]@{suite=$key;status='passed';elapsedSeconds=$watch.Elapsed.TotalSeconds;output=$output.Trim()}
}
if($AsJson) { ConvertTo-Json -InputObject @($results) -Depth 10 } else { $results | ForEach-Object { [pscustomobject]$_ } }
