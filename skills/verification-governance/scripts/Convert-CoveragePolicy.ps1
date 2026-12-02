#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourcePath,
    [string]$CandidatePath,
    [string]$ReportPath
)
. "$PSScriptRoot/Common.ps1"

Import-Module powershell-yaml -RequiredVersion 0.4.12 -ErrorAction Stop
$sourceFile = Get-Item -LiteralPath $SourcePath
if ($sourceFile -isnot [IO.FileInfo] -or $sourceFile.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw 'The source policy must be a regular file.'
}
$sourceBytes = [IO.File]::ReadAllBytes($sourceFile.FullName)
$encoding = [Text.UTF8Encoding]::new($false, $true)
try {
    $documents = @(ConvertFrom-Yaml -Yaml $encoding.GetString($sourceBytes).TrimStart([char]0xFEFF) -Ordered -AllDocuments)
}
catch {
    throw "Invalid coverage policy YAML: $($_.Exception.Message)"
}
if ($documents.Count -ne 1) { throw 'Coverage policy must contain exactly one YAML document.' }
$source = $documents[0]
if ($source -isnot [System.Collections.IDictionary] -or !$source.Contains('version') -or $source.version -ne 1) {
    throw 'Migration source must be version 1.'
}
try {
    Assert-Schema (ConvertTo-Json -InputObject $source -Depth 100) 'coverage-policy-v1.schema.json'
}
catch {
    throw "Invalid coverage policy v1: $($_.Exception.Message)"
}

$template = Join-Path $PSScriptRoot '../templates/coverage-policy.yaml'
$candidate = ConvertFrom-Yaml -Yaml (Get-Content -LiteralPath $template -Raw) -Ordered
$retained = [Collections.Generic.List[string]]::new()
$added = [Collections.Generic.List[object]]::new()

function Copy-Settings($Target, $Original, [string]$Prefix) {
    foreach ($key in @($Target.Keys)) {
        $path = if ($Prefix) { "$Prefix.$key" } else { $key }
        if ($path -cin 'version', 'approval') { continue }
        $exists = $null -ne $Original -and $Original.Contains($key)
        if ($Target[$key] -is [System.Collections.IDictionary]) {
            $previous = if ($exists) { $Original[$key] }
            Copy-Settings $Target[$key] $previous $path
        } elseif ($exists) {
            $Target[$key] = $Original[$key]
            $retained.Add($path)
        } else {
            $added.Add([ordered]@{ path = $path; proposedValue = $Target[$key]; requiresApproval = $true })
        }
    }
}

# Check that a future template revision cannot silently drop a v1 setting.
function Assert-Mapping($Original, $Target, [string]$Prefix) {
    foreach ($key in $Original.Keys) {
        $path = if ($Prefix) { "$Prefix.$key" } else { $key }
        if (!$Target.Contains($key)) { throw "Migration has no mapping for '$path'. A migration decision is required." }
        if ($Original[$key] -is [System.Collections.IDictionary]) {
            if ($Target[$key] -isnot [System.Collections.IDictionary]) {
                throw "Migration has incompatible types for '$path'. A migration decision is required."
            }
            Assert-Mapping $Original[$key] $Target[$key] $path
        }
    }
}

Assert-Mapping $source $candidate ''
Copy-Settings $candidate $source ''
$candidate.approval.status = 'pending'
$candidate.approval.approvedBy = $null
Assert-Schema (ConvertTo-Json -InputObject $candidate -Depth 100) 'coverage-policy.schema.json'

$yaml = (ConvertTo-Yaml -Data $candidate).Replace("`r`n", "`n").TrimEnd("`n") + "`n"
$sourceSha = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($sourceBytes)).ToLowerInvariant()
$candidateSha = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($encoding.GetBytes($yaml))).ToLowerInvariant()
$report = [ordered]@{
    schemaVersion = 1
    source = [ordered]@{ version = 1; sha256 = $sourceSha; approval = $source.approval }
    candidate = [ordered]@{ version = 2; sha256 = $candidateSha; approval = $candidate.approval }
    retained = $retained.ToArray()
    added = $added.ToArray()
    renamed = @()
    moved = @()
    removed = @()
    changed = @(
        [ordered]@{ path = 'version'; before = 1; after = 2; requiresApproval = $true }
        [ordered]@{ path = 'approval'; before = $source.approval; after = $candidate.approval; requiresApproval = $true }
    )
    decisions = @('Review every added setting and explicitly approve the exact v2 candidate before installing it as the project policy.')
}

function Resolve-NewOutput([string]$Path) {
    $absolute = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    if (Test-Path -LiteralPath $absolute) { throw "Output already exists: $absolute" }
    $parent = Split-Path -Parent $absolute
    if (!(Test-Path -LiteralPath $parent -PathType Container)) { throw "Output directory does not exist: $parent" }
    return $absolute
}
function Write-NewOutput([string]$Path, [string]$Content) {
    $bytes = $encoding.GetBytes($Content)
    $stream = [IO.File]::Open($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
    try { $stream.Write($bytes, 0, $bytes.Length) }
    finally { $stream.Dispose() }
}

$candidateOutput = if ($CandidatePath) { Resolve-NewOutput $CandidatePath }
$reportOutput = if ($ReportPath) { Resolve-NewOutput $ReportPath }
$comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
if ($candidateOutput -and $reportOutput -and [string]::Equals($candidateOutput, $reportOutput, $comparison)) {
    throw 'Candidate and report outputs must be distinct files.'
}
if ($candidateOutput) { Write-NewOutput $candidateOutput $yaml }
if ($reportOutput) {
    $json = (ConvertTo-Json -InputObject $report -Depth 100).Replace("`r`n", "`n") + "`n"
    Write-NewOutput $reportOutput $json
}

[pscustomobject]@{ Candidate = $candidate; Report = $report }
