#requires -Version 7.4
param([Parameter(Mandatory)][string]$ProjectRoot,[Parameter(Mandatory)][string[]]$Paths)
. "$PSScriptRoot/Common.ps1"
$result = [ordered]@{}
foreach ($p in $Paths) { $result[$p] = Get-Hash $ProjectRoot $p }
$result | ConvertTo-Json
