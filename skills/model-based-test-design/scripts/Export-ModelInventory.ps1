#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$Manifest
)
$skills = "$PSScriptRoot/../.."
. "$skills/verification-governance/scripts/Common.ps1"

$path = Resolve-Artifact $ProjectRoot $Manifest
$null = & "$skills/literate-specification/scripts/Test-LiterateModel.ps1" -ProjectRoot $ProjectRoot -Manifest $path -InputsOnly
$model = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable
$requirements = Get-Content -LiteralPath (Resolve-Artifact $ProjectRoot $model.requirementsArtifact) -Raw | ConvertFrom-Json -AsHashtable

$inputs = [ordered]@{}
$dependencies = @($Manifest) + @($model.inputs.Keys) + @(
    $model.generated | ForEach-Object { "$($model.outputRoot)/$($_.path)" }
)
foreach ($dependency in ($dependencies | Sort-Object -CaseSensitive -Unique)) {
    $inputs[$dependency] = Get-Hash $ProjectRoot $dependency
}
Assert-Hashes $model.inputs $ProjectRoot @($model.requirementsArtifact, $model.architectureArtifact)
foreach ($generated in $model.generated) {
    if ($inputs["$($model.outputRoot)/$($generated.path)"] -cne $generated.sha256) {
        throw "Stale generated artifact: $($generated.path)"
    }
}

# Use approved intent IDs for invariants and manifest action IDs for transitions.
$targets = @(
    foreach ($requirement in $requirements.requirements) {
        if ($requirement.id -cnotin $model.requirementIds) { continue }
        foreach ($intent in $requirement.formalVerification.propertyIntent) {
            if ($intent.classification -ceq 'safety') {
                [ordered]@{ id=$intent.id; kind='invariant'; requirements=@($requirement.id); source=$Manifest }
            }
        }
    }
    foreach ($action in $model.actions) {
        if (@($model.observables | Where-Object { $action.id -cin $_.actionIds }).Count) {
            [ordered]@{ id=$action.id; kind='transition'; requirements=@($action.requirementIds); source=$Manifest }
        }
    }
)
$ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($target in $targets) {
    if (-not $ids.Add($target.id)) { throw "Duplicate inventory target: $($target.id)" }
}
$json = ConvertTo-Json -InputObject ([ordered]@{ schemaVersion=1; inputs=$inputs; targets=$targets }) -Depth 100
if (-not (Test-Json -Json $json -SchemaFile "$PSScriptRoot/../schemas/model-inventory.schema.json")) {
    throw 'Generated model inventory does not satisfy the design schema.'
}
$json
