#requires -Version 7.4
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
function Resolve-Artifact([string]$Root,[string]$Relative) {
    if ($Relative -notmatch '^[^/\:]+(?:/[^/\:]+)*$' -or ($Relative.Split('/') | Where-Object { $_ -in '.', '..' })) { throw "Invalid relative path: $Relative" }
    $p = (Resolve-Path -LiteralPath $Root).Path
    foreach ($part in $Relative.Split('/')) {
        $p = Join-Path $p $part
        $item = Get-Item -LiteralPath $p -Force
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Reparse point: $p" }
    }
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "Not a file: $p" }
    return $p
}
function Get-Hash([string]$Root,[string]$Relative) { (Get-FileHash -LiteralPath (Resolve-Artifact $Root $Relative) -Algorithm SHA256).Hash.ToLowerInvariant() }
function Assert-Schema([string]$Json,[string]$Name) {
    if (-not (Test-Json -Json $Json -SchemaFile (Join-Path $PSScriptRoot "../schemas/$Name") -ErrorAction Stop)) { throw "Schema invalid: $Name" }
}
function Assert-Hashes($Map,[string]$Root,[string[]]$Required) {
    foreach ($key in $Required) { if (-not $Map.Contains($key)) { throw "Missing mandatory input: $key" } }
    foreach ($key in $Map.Keys) { if ($Map[$key] -cne (Get-Hash $Root $key)) { throw "Stale artifact: $key" } }
}
function Read-Policy([string]$Root) {
    Import-Module powershell-yaml -RequiredVersion 0.4.12 -ErrorAction Stop
    $p = ConvertFrom-Yaml -Yaml (Get-Content -LiteralPath (Resolve-Artifact $Root 'coverage-policy.yaml') -Raw) -Ordered
    Assert-Schema (ConvertTo-Json -InputObject $p -Depth 100) 'coverage-policy.schema.json'
    if ($p.formalModeling.preferredLanguage -cnotin $p.formalModeling.supportedLanguages) { throw 'Preferred language not supported' }
    return $p
}
function Read-Record([string]$Path,[string]$Schema) {
    $raw = Get-Content -LiteralPath $Path -Raw
    Assert-Schema $raw $Schema
    return (ConvertFrom-Json -InputObject $raw -AsHashtable)
}
