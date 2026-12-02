#requires -Version 7.4
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
function Throw-GovernanceDiagnostic(
    [string]$Code,[string]$Message,[string]$ArtifactPath,$Details=@{},[string]$NextAction=''
) {
    $exception = [IO.InvalidDataException]::new($Message)
    $exception.Data['GovernanceDiagnostic'] = [ordered]@{
        code=$Code; severity='error'; message=$Message; producer='verification-governance'
        artifactPath=$ArtifactPath; details=$Details; nextAction=$NextAction
    }
    throw [Management.Automation.ErrorRecord]::new($exception,$Code,'InvalidData',$ArtifactPath)
}

function Get-GovernanceDiagnostic([Management.Automation.ErrorRecord]$ErrorRecord) {
    for ($cause = $ErrorRecord.Exception; $null -ne $cause; $cause = $cause.InnerException) {
        if ($cause.Data.Contains('GovernanceDiagnostic')) { return $cause.Data['GovernanceDiagnostic'] }
    }
}

function Assert-ArtifactPath([string]$Relative) {
    if (!$Relative -or $Relative -match '[\\:<>|?*"\x00-\x1f]' -or
        ($Relative.Split('/') | Where-Object { !$_.Length -or $_ -in '.', '..' -or $_ -match '[. ]$' })) {
        Throw-GovernanceDiagnostic ARTIFACT_PATH_NONCANONICAL "Invalid relative path: $Relative" $Relative
    }
}

function Assert-UniqueArtifactPaths([string[]]$Paths) {
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($path in $Paths) {
        Assert-ArtifactPath $path
        if (!$seen.Add($path)) {
            Throw-GovernanceDiagnostic ARTIFACT_IDENTITY_DUPLICATE "Duplicate artifact identity: $path" $path
        }
    }
}

function Resolve-Artifact([string]$Root,[string]$Relative) {
    Assert-ArtifactPath $Relative
    $p = (Resolve-Path -LiteralPath $Root).Path
    foreach ($part in $Relative.Split('/')) {
        $requested = Join-Path $p $part
        # Get-Item alone can resolve alternate case and 8.3 names on Windows.
        $entries = [IO.Directory]::EnumerateFileSystemEntries($p,$part)
        $exact = $entries | Where-Object { [IO.Path]::GetFileName($_) -ceq $part } | Select-Object -First 1
        if (!$exact) {
            if (Test-Path -LiteralPath $requested) {
                Throw-GovernanceDiagnostic ARTIFACT_PATH_NONCANONICAL "Artifact spelling differs from the directory entry: $Relative" $Relative
            }
            Throw-GovernanceDiagnostic ARTIFACT_NOT_FOUND "Artifact does not exist: $Relative" $Relative
        }
        $item = Get-Item -LiteralPath $exact -Force
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint -or $item.LinkType -eq 'HardLink') {
            Throw-GovernanceDiagnostic ARTIFACT_PATH_NONCANONICAL "Linked artifact is not a canonical identity: $Relative" $Relative
        }
        $p = $item.FullName
    }
    if (!$item -or $item.PSIsContainer) { Throw-GovernanceDiagnostic ARTIFACT_NOT_FOUND "Not a file: $p" $Relative }
    return $p
}
function Get-Hash([string]$Root,[string]$Relative) { (Get-FileHash -LiteralPath (Resolve-Artifact $Root $Relative) -Algorithm SHA256).Hash.ToLowerInvariant() }
function Assert-Schema([string]$Json,[string]$Name) {
    if (-not (Test-Json -Json $Json -SchemaFile (Join-Path $PSScriptRoot "../schemas/$Name") -ErrorAction Stop)) { throw "Schema invalid: $Name" }
}
function Assert-Hashes($Map,[string]$Root,[string[]]$Required) {
    Assert-UniqueArtifactPaths @($Map.Keys)
    foreach ($key in $Required) { if ($key -cnotin $Map.Keys) { throw "Missing mandatory input: $key" } }
    foreach ($key in $Map.Keys) { if ($Map[$key] -cne (Get-Hash $Root $key)) { Throw-GovernanceDiagnostic EVIDENCE_STALE "Stale artifact: $key" $key } }
}
function Read-Policy([string]$Root) {
    Import-Module powershell-yaml -RequiredVersion 0.4.12 -ErrorAction Stop
    $path = 'coverage-policy.yaml'
    $raw = Get-Content -LiteralPath (Resolve-Artifact $Root $path) -Raw
    try { $documents = @(ConvertFrom-Yaml -Yaml $raw -Ordered -AllDocuments) }
    catch { Throw-GovernanceDiagnostic POLICY_SCHEMA_INVALID "Invalid policy YAML: $($_.Exception.Message)" $path }
    if ($documents.Count -ne 1) {
        Throw-GovernanceDiagnostic POLICY_SCHEMA_INVALID 'Coverage policy must contain exactly one YAML document' $path
    }
    $p = $documents[0]
    if ($p -isnot [System.Collections.IDictionary] -or !$p.Contains('version')) {
        Throw-GovernanceDiagnostic POLICY_SCHEMA_INVALID 'Coverage policy must declare a version' $path
    }
    if ($p.version -cne 2) {
        Throw-GovernanceDiagnostic POLICY_VERSION_UNSUPPORTED "Unsupported coverage policy version $($p.version). Official gates require v2. Use Convert-CoveragePolicy.ps1 to prepare a candidate for approval." $path @{
            actualVersion=$p.version; supportedVersions=@(2)
        } 'Prepare a v2 candidate and obtain explicit approval.'
    }
    $schema = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../schemas/coverage-policy.schema.json') -Raw | ConvertFrom-Json -AsHashtable
    $missing = @($schema.required | Where-Object { $_ -cnotin $p.Keys })
    if ($missing.Count) {
        Throw-GovernanceDiagnostic POLICY_REQUIRED_SECTION_MISSING "Missing mandatory policy sections: $($missing -join ', ')" $path @{missingSections=$missing}
    }
    try { Assert-Schema (ConvertTo-Json -InputObject $p -Depth 100) 'coverage-policy.schema.json' }
    catch { Throw-GovernanceDiagnostic POLICY_SCHEMA_INVALID $_.Exception.Message $path }
    if ($p.formalModeling.preferredLanguage -cnotin $p.formalModeling.supportedLanguages) {
        Throw-GovernanceDiagnostic POLICY_SCHEMA_INVALID 'Preferred language not supported' $path
    }
    return $p
}
function Assert-UniqueJsonKeys([string]$Json) {
    function Visit-JsonElement([Text.Json.JsonElement]$Element) {
        if ($Element.ValueKind -eq [Text.Json.JsonValueKind]::Object) {
            $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            foreach ($member in $Element.EnumerateObject()) {
                if (!$seen.Add($member.Name)) {
                    Throw-GovernanceDiagnostic ARTIFACT_IDENTITY_DUPLICATE "Duplicate JSON member: $($member.Name)" $member.Name
                }
                Visit-JsonElement $member.Value
            }
        } elseif ($Element.ValueKind -eq [Text.Json.JsonValueKind]::Array) {
            foreach ($entry in $Element.EnumerateArray()) { Visit-JsonElement $entry }
        }
    }
    $document = [Text.Json.JsonDocument]::Parse($Json)
    try { Visit-JsonElement $document.RootElement } finally { $document.Dispose() }
}

function Read-Record([string]$Path,[string]$Schema) {
    $raw = Get-Content -LiteralPath $Path -Raw
    Assert-UniqueJsonKeys $raw
    Assert-Schema $raw $Schema
    return (ConvertFrom-Json -InputObject $raw -AsHashtable)
}
