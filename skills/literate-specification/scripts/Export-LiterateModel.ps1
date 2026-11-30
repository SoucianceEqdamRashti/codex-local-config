#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Specification,
    [Parameter(Mandatory)][string]$OutputRoot,
    [switch]$Check
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot/LiterateModel.ps1"

$source = Read-LiterateSource (Get-Item -LiteralPath $Specification).FullName
$output = [IO.Path]::GetFullPath($OutputRoot, (Get-Location).ProviderPath)
$plan = foreach ($artifact in $source.Artifacts) {
    $target = Join-Path $output $artifact.Path
    Assert-DirectoryChain (Split-Path -Parent $target)
    $existing = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
    if ($null -ne $existing) {
        if ($existing.PSIsContainer -or $existing.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Unsafe generated output: $target"
        }
        if ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ine $artifact.Sha256) {
            throw "Generated artifact drift or existing unrelated file: $target"
        }
    } elseif ($Check) { throw "Missing generated artifact: $target" }
    [pscustomobject]@{ Target=$target; Artifact=$artifact; Create=($null -eq $existing) }
}

foreach ($item in $plan) {
    if ($item.Create) {
        $directory = Split-Path -Parent $item.Target
        $null = [IO.Directory]::CreateDirectory($directory)
        Assert-DirectoryChain $directory
        $temp = Join-Path $directory ('.literate-' + [guid]::NewGuid().ToString('N'))
        $stream = [IO.File]::Open($temp, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try {
            try { $stream.Write($item.Artifact.Bytes) } finally { $stream.Dispose() }
            [IO.File]::Move($temp, $item.Target, $false)
        } finally { [IO.File]::Delete($temp) }
    }
    $item.Artifact | Select-Object Path, Language, Sha256
}
