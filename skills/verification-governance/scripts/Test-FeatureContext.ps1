#requires -Version 7.4
param([Parameter(Mandatory)][string]$ProjectRoot,[Parameter(Mandatory)][string]$RequirementsPath,[Parameter(Mandatory)]$Inputs)
. "$PSScriptRoot/Common.ps1"
if ($RequirementsPath -cnotmatch '^engineering/features/[^/]+/resolved/requirements\.json$') { return }
$p = $RequirementsPath -replace 'requirements\.json$','feature-context.json'
Assert-Hashes $Inputs $ProjectRoot @($p,$RequirementsPath)
$contextJson = Get-Content -LiteralPath (Resolve-Artifact $ProjectRoot $p) -Raw
Assert-UniqueJsonKeys $contextJson
$c = $contextJson | ConvertFrom-Json -AsHashtable
if ($c.requirementsPath -cne $RequirementsPath -or $c.requirementsSha256 -cne (Get-Hash $ProjectRoot $RequirementsPath)) { throw 'Resolved requirements mismatch' }
if ($c.schemaVersion -cnotin @(1,2)) { throw 'Unsupported feature context version' }
$required = @('coverage-policy.yaml')
if ($c.schemaVersion -eq 1) { $required += 'engineering/feature-index.json' }
Assert-Hashes $c.inputs $ProjectRoot $required
Assert-Hashes $Inputs $ProjectRoot @($c.inputs.Keys)
$fresh = & "$PSScriptRoot/Resolve-FeatureContext.ps1" -ProjectRoot $ProjectRoot -FeatureId $c.featureId -ContextVersion $c.schemaVersion -IncludeView | ConvertFrom-Json -AsHashtable
if ($fresh.context.requirementsPath -cne $RequirementsPath) { throw 'Resolved requirements path changed' }
$actualView = Get-Content -LiteralPath (Resolve-Artifact $ProjectRoot $RequirementsPath) -Raw
$actualContext = $contextJson
Assert-UniqueJsonKeys $actualView
if ($c.schemaVersion -eq 1) {
    # Old generators used the platform newline in derived artifacts.
    $fresh.context.requirementsSha256 = $c.requirementsSha256
    $actualView = ConvertTo-Json -Depth 100 -InputObject (ConvertFrom-Json -AsHashtable $actualView)
    $actualContext = ConvertTo-Json -Depth 100 -InputObject $c
    $expectedView = ConvertTo-Json -Depth 100 -InputObject $fresh.requirements
    $expectedContext = ConvertTo-Json -Depth 100 -InputObject $fresh.context
} else {
    $expectedView = (ConvertTo-Json -Depth 100 -InputObject $fresh.requirements).Replace("`r`n", "`n") + "`n"
    $expectedContext = (ConvertTo-Json -Depth 100 -InputObject $fresh.context).Replace("`r`n", "`n") + "`n"
    $encoder = [Text.UTF8Encoding]::new($false)
    foreach ($entry in @(@($RequirementsPath,$expectedView),@($p,$expectedContext))) {
        $expectedHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($encoder.GetBytes($entry[1]))).ToLowerInvariant()
        if ((Get-Hash $ProjectRoot $entry[0]) -cne $expectedHash) { throw "Feature context differs from canonical resolution: $($entry[0])" }
    }
}
if ($actualView -cne $expectedView -or $actualContext -cne $expectedContext) { throw 'Feature context differs from canonical resolution' }
