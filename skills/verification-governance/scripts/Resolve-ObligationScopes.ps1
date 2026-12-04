#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$RequirementsPath,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Inputs,
    [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Obligations,
    [string]$PlanPath
)

. "$PSScriptRoot/Common.ps1"

$context = $null
if ($RequirementsPath -cmatch '^engineering/features/[^/]+/resolved/requirements\.json$') {
    & "$PSScriptRoot/Test-FeatureContext.ps1" -ProjectRoot $ProjectRoot -RequirementsPath $RequirementsPath -Inputs $Inputs
    $contextPath = $RequirementsPath -replace 'requirements\.json$','feature-context.json'
    $context = Get-Content -LiteralPath (Resolve-Artifact $ProjectRoot $contextPath) -Raw | ConvertFrom-Json -AsHashtable
} elseif (@($Inputs.Keys | Where-Object { $_ -cmatch '/resolved/feature-context\.json$' }).Count -or
    (($RequirementsPath -cmatch '^engineering/features/[^/]+/' -or $PlanPath -cmatch '^engineering/features/[^/]+/') -and
    (Test-Path -LiteralPath (Join-Path $ProjectRoot 'engineering/feature-index.json') -PathType Leaf))) {
    throw 'A feature obligation plan must use its authoritative resolved requirements and context'
}

$required = [ordered]@{
    consumer = [Collections.Generic.List[string]]::new()
    owner = [Collections.Generic.List[string]]::new()
    system = [Collections.Generic.List[string]]::new()
}
$seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$classified = foreach ($obligation in $Obligations) {
    $id = $obligation.id
    if (!$seen.Add($id) -or !$obligation.requirementIds.Count) { throw "Invalid obligation inventory member: $id" }
    $requirements = foreach ($requirementId in $obligation.requirementIds) {
        if ($context -and $requirementId -cnotin $context.requirementOwners.Keys) {
            throw "Unknown requirement owner for obligation ${id}: $requirementId"
        }
        $responsibility = if ($context -and $context.schemaVersion -eq 2) {
            $context.requirementResponsibilities[$requirementId]
        } else {
            @{
                scope='consumer'; ownerFeatureId=$null
                ownerPath=if ($context) { $context.requirementOwners[$requirementId] } else { $RequirementsPath }
            }
        }
        if ($responsibility.scope -cnotin @('consumer','owner','system') -or
            [string]::IsNullOrWhiteSpace($responsibility.ownerPath) -or
            ($context -and $responsibility.ownerPath -cne $context.requirementOwners[$requirementId])) {
            throw "Invalid requirement responsibility for obligation ${id}: $requirementId"
        }
        $relationship = switch -CaseSensitive ($responsibility.scope) {
            'owner' { 'capability-owner' }
            'system' { 'system' }
            default {
                if (!$context -or $responsibility.ownerFeatureId -ceq $context.featureId -or
                    ($context.schemaVersion -eq 1 -and $responsibility.ownerPath.StartsWith(
                        ($RequirementsPath -replace '/resolved/requirements\.json$','/'), [StringComparison]::Ordinal))) {
                    'feature-local'
                } else { 'inherited-consumer' }
            }
        }
        [pscustomobject]@{
            id=$requirementId; scope=$responsibility.scope; ownerFeatureId=$responsibility.ownerFeatureId
            ownerPath=$responsibility.ownerPath; classification=$relationship
        }
    }
    $scopes = @($requirements.scope | Select-Object -Unique)
    if ($scopes.Count -ne 1) { throw "Conflicting acceptance scopes for obligation ${id}: $($scopes -join ', ')" }
    $scope = $scopes[0]
    $owners = @($requirements.ownerFeatureId | Select-Object -Unique)
    if ($scope -ceq 'owner' -and ($owners.Count -ne 1 -or [string]::IsNullOrWhiteSpace($owners[0]))) {
        throw "Conflicting capability owners for obligation $id"
    }
    $required[$scope].Add($id)
    [pscustomobject]@{
        id=$id; scope=$scope; requirements=@($requirements)
        authorityFeatureId=if ($scope -ceq 'owner') { $owners[0] } elseif ($context) { $context.featureId }
    }
}

[pscustomobject]@{
    FeatureId=if ($context) { $context.featureId }
    RequiredIdsByScope=[ordered]@{
        consumer=@($required.consumer | Sort-Object -CaseSensitive)
        owner=@($required.owner | Sort-Object -CaseSensitive)
        system=@($required.system | Sort-Object -CaseSensitive)
    }
    Obligations=@($classified | Sort-Object id -CaseSensitive)
}
