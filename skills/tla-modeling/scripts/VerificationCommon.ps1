#requires -Version 7.4
$Governance = Join-Path $PSScriptRoot '../../verification-governance/scripts'
. "$Governance/Common.ps1"

function Read-SkillJson([string]$Path, [string]$Schema) {
    $json = Get-Content -LiteralPath $Path -Raw
    if (-not (Test-Json -Json $json -SchemaFile $Schema)) { throw "Invalid record: $Path" }
    ConvertFrom-Json -InputObject $json -AsHashtable
}

function Save-SkillJson($Value, [string]$Path) {
    ConvertTo-Json -InputObject $Value -Depth 50 | Set-Content -LiteralPath $Path -Encoding utf8
}

function New-RunDirectory([string]$Root, [string]$Relative) {
    if ($Relative -cnotmatch '^[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*$') { throw "Unsafe run directory: $Relative" }
    $path = (Resolve-Path -LiteralPath $Root).Path
    $parts = $Relative.Split('/')
    for ($i = 0; $i -lt $parts.Length; $i++) {
        $path = Join-Path $path $parts[$i]
        if (Test-Path -LiteralPath $path) {
            $item = Get-Item -LiteralPath $path -Force
            if ($i -eq $parts.Length - 1 -or -not $item.PSIsContainer -or
                ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Unsafe or existing run path: $path" }
        } else {
            $null = New-Item -ItemType Directory -Path $path
        }
    }
    $path
}

function Invoke-CheckerProcess([string]$Executable, [string[]]$Arguments, [string]$Directory, [string]$Log, [int]$Seconds) {
    $info = [Diagnostics.ProcessStartInfo]::new($Executable)
    $info.WorkingDirectory = $Directory
    $info.UseShellExecute = $false
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($variable in 'JAVA_TOOL_OPTIONS', 'JDK_JAVA_OPTIONS', '_JAVA_OPTIONS') {
        $null = $info.Environment.Remove($variable)
    }
    foreach ($argument in $Arguments) { $info.ArgumentList.Add($argument) }
    $process = [Diagnostics.Process]::Start($info)
    try {
        $process.StandardInput.Close()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        $timedOut = -not $process.WaitForExit($Seconds * 1000)
        if ($timedOut) {
            try { $process.Kill($true) } catch [InvalidOperationException] { if (-not $process.HasExited) { throw } }
            if (-not $process.WaitForExit(5000)) { throw 'Checker did not stop after timeout' }
        }
        if (-not [Threading.Tasks.Task]::WaitAll(@($stdout, $stderr), 5000)) { throw 'Checker output streams did not close' }
        $stdout.Result + [Environment]::NewLine + $stderr.Result | Set-Content -LiteralPath $Log -Encoding utf8
        @{
            timedOut = $timedOut
            exitCode = $process.ExitCode
            command = ConvertTo-Json -Compress -InputObject (@($Executable) + $Arguments)
        }
    } finally { $process.Dispose() }
}
