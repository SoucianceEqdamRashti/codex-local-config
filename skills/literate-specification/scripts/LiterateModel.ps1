#requires -Version 7.4

function Assert-PortablePath([string]$Path) {
    foreach ($segment in $Path.Split('/')) {
        if ($segment -cnotmatch '^[A-Za-z0-9_][A-Za-z0-9_.-]*$' -or $segment.EndsWith('.') -or
            $segment -match '^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') {
            throw "Unsafe relative path: $Path"
        }
    }
}

function Assert-DirectoryChain([string]$Path) {
    for ($dir = [IO.DirectoryInfo]::new($Path); $null -ne $dir; $dir = $dir.Parent) {
        $item = Get-Item -LiteralPath $dir.FullName -Force -ErrorAction SilentlyContinue
        if ($null -ne $item -and (-not $item.PSIsContainer -or
            $item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Unsafe directory or reparse point: $($dir.FullName)"
        }
    }
}

function Read-LiterateSource([string]$Specification) {
    $outputs = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    $ordered = [System.Collections.Generic.List[object]]::new()
    $sections = [System.Collections.Generic.Dictionary[string, System.Text.StringBuilder]]::new([StringComparer]::Ordinal)
    $heading = $null
    $fragment = $null
    $open = $null
    $comment = $false
    $lineNumber = 0
    $bytes = [IO.File]::ReadAllBytes($Specification)
    $source = [Text.UTF8Encoding]::new($false, $true).GetString($bytes).TrimStart([char]0xfeff)
    foreach ($line in ($source -split '\r\n|\n|\r')) {
        $lineNumber++
        if ($open) {
            if ($line -match ('^ {0,3}' + [regex]::Escape([string]$open[0]) + '{' + $open.Length + ',}[ \t]*$')) {
                $open = $null
                $fragment = $null
                continue
            }
            if ($fragment) { [void]$fragment.Text.Append($line).Append([char]10) }
            continue
        }
        if ($comment) {
            if ($line.Contains('-->')) { $comment = $false }
            continue
        }
        if ($line -match '^\s*<!--') {
            $comment = -not $line.Contains('-->')
            continue
        }
        if ($line -match '^ {0,3}(?<fence>[~]{3,}|[\x60]{3,})(?<info>.*)$') {
            $open = $Matches.fence
            $info = $Matches.info.Trim()
            if ($info -cnotmatch '^(quint|tla|tlacfg)\s+\S') { continue }
            if ($info -cnotmatch '^(?<lang>quint|tla|tlacfg)[ \t]+(?<path>\S+)[ \t]+(?<op>=|\+=)$') {
                throw "Malformed directive at line $lineNumber : $info"
            }
            $lang, $path, $op = $Matches.lang, $Matches.path, $Matches.op
            Assert-PortablePath $path
            $extension = @{quint='.qnt'; tla='.tla'; tlacfg='.cfg'}[$lang]
            if ([IO.Path]::GetExtension($path) -cne $extension) { throw "Extension must be $extension : $path" }
            $previous = $null
            if ($outputs.TryGetValue($path, [ref]$previous)) {
                if ($op -ceq '=' -or $path -cne $previous.Path -or $lang -cne $previous.Language) {
                    throw "Conflicting definition: $path"
                }
                $fragment = $previous
            } else {
                if ($op -ceq '+=') { throw "Append requires a prior definition: $path" }
                foreach ($existing in $outputs.Keys) {
                    if ($path.StartsWith("$existing/", [StringComparison]::OrdinalIgnoreCase) -or
                        $existing.StartsWith("$path/", [StringComparison]::OrdinalIgnoreCase)) {
                        throw "Conflicting output paths: $path and $existing"
                    }
                    $left, $right = $path.Split('/'), $existing.Split('/')
                    for ($i = 0; $i -lt [Math]::Min($left.Count, $right.Count) - 1; $i++) {
                        if ($left[$i] -ine $right[$i]) { break }
                        if ($left[$i] -cne $right[$i]) { throw "Conflicting output paths: $path and $existing" }
                    }
                }
                $fragment = [pscustomobject]@{ Path=$path; Language=$lang; Text=[System.Text.StringBuilder]::new() }
                $outputs.Add($path, $fragment)
                $ordered.Add($fragment)
            }
            if ($heading -ceq 'Executable formal source') { [void]$sections[$heading].Append('source') }
            continue
        }
        if ($line -match '^##[ \t]+(?<heading>\S.*?)[ \t]*$') {
            $heading = $Matches.heading
            if ($sections.ContainsKey($heading)) { throw "Duplicate specification section: $heading" }
            $sections.Add($heading, [System.Text.StringBuilder]::new())
        } elseif ($heading) {
            [void]$sections[$heading].AppendLine($line)
        }
    }
    if ($open) { throw 'Unclosed fence in Markdown.' }
    if ($comment) { throw 'Unclosed HTML comment in Markdown.' }
    if (-not $ordered.Count) { throw 'No executable blocks found.' }
    $encoding = [Text.UTF8Encoding]::new($false, $true)
    $artifacts = foreach ($output in $ordered) {
        if (-not $output.Text.ToString().Trim()) { throw "Empty executable output: $($output.Path)" }
        $code = $encoding.GetBytes($output.Text.ToString())
        [pscustomobject]@{
            Path=$output.Path; Language=$output.Language; Bytes=$code
            Sha256=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($code)).ToLowerInvariant()
        }
    }
    [pscustomobject]@{ Artifacts=@($artifacts); Sections=$sections }
}
