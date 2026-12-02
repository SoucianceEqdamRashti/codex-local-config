#requires -Version 7.4
$ErrorActionPreference = 'Stop'
$governance = Join-Path $PSScriptRoot '..'
$convert = Join-Path $governance 'scripts/Convert-CoveragePolicy.ps1'
$validate = Join-Path $governance 'scripts/Test-CoveragePolicy.ps1'
$fixture = Join-Path $PSScriptRoot 'fixtures/approved-v1.yaml'
$work = [IO.Directory]::CreateTempSubdirectory('policy-migration-')
$source = Join-Path $work.FullName 'source.yaml'
$candidate = Join-Path $work.FullName 'coverage-policy.yaml'
$report = Join-Path $work.FullName 'report.json'
function Assert($Condition, [string]$Message) { if (!$Condition) { throw $Message } }
function Reject([scriptblock]$Action, [string]$Diagnostic) {
    try { & $Action | Out-Null }
    catch {
        if ($_.Exception.Message -like "*$Diagnostic*") { return }
        throw
    }
    throw "Expected rejection matching '$Diagnostic'"
}
try {
    $fixtureText = Get-Content -LiteralPath $fixture -Raw
    $v1 = $fixtureText.Replace('propertyBasedIterations: 20000, mutationScore: 95', 'propertyBasedIterations: 24000, mutationScore: 98').Replace('requirementsCoverage: 100', 'requirementsCoverage: 98')
    $v1 | Set-Content -LiteralPath $source
    $before = (Get-FileHash -LiteralPath $source).Hash
    $first = & $convert -SourcePath $source
    $second = & $convert -SourcePath $source -CandidatePath $candidate -ReportPath $report
    Assert ($first.report.source.sha256 -ceq $before.ToLowerInvariant()) 'Migration did not pin exact source bytes.'
    Assert ((Get-FileHash -LiteralPath $source).Hash -ceq $before) 'Migration modified the source.'
    Assert ($second.candidate.riskProfiles.critical.propertyBasedIterations -eq 24000) 'Migration changed the critical property budget.'
    Assert ($second.candidate.riskProfiles.critical.mutationScore -eq 98) 'Migration changed the critical mutation threshold.'
    Assert ($second.candidate.testDesign.requirementsCoverage -eq 98) 'Migration changed the requirements threshold.'
    Assert ($second.candidate.approval.status -ceq 'pending' -and $null -eq $second.candidate.approval.approvedBy) 'Migration transferred approval.'
    Assert ($first.report.source.approval.status -ceq 'approved') 'The report lost original approval provenance.'
    Assert ($first.report.added.Where({ !$_.requiresApproval }).Count -eq 0) 'The report permits additions without approval.'
    Assert ($first.report.added.path -ccontains 'formalVerification.requireModelChecking') 'A new mandatory setting is absent from the report.'
    Assert (($first.report | ConvertTo-Json -Depth 100) -ceq ($second.report | ConvertTo-Json -Depth 100)) 'Report differs for identical source inputs.'
    Assert ((Get-FileHash -LiteralPath $candidate).Hash.ToLowerInvariant() -ceq $first.report.candidate.sha256) 'Candidate file bytes differ from the deterministic preview.'
    $null = & $validate -ProjectRoot $work.FullName
    Reject { & $validate -ProjectRoot $work.FullName -RequireApproved } 'approv'
    Reject { & $convert -SourcePath $source -CandidatePath $source } 'already exists'
    Reject { & $convert -SourcePath $source -CandidatePath $candidate } 'already exists'

    $v2 = Get-Content -LiteralPath $candidate -Raw
    $v2.Replace('status: pending', 'status: approved').Replace('approvedBy: null', 'approvedBy: fixture-reviewer') | Set-Content -LiteralPath $candidate
    $null = & $validate -ProjectRoot $work.FullName -RequireApproved
    Reject { & $convert -SourcePath $candidate } 'source must be version 1'
    $v1.Replace('status: approved', 'status: unapproved').Replace('approvedBy: requester', 'approvedBy: null') | Set-Content -LiteralPath $source
    $unapproved = & $convert -SourcePath $source
    Assert ($unapproved.candidate.approval.status -ceq 'pending') 'Unapproved input became approved.'
    "$v1`nevidence: {}" | Set-Content -LiteralPath $source
    Reject { & $convert -SourcePath $source } 'Invalid coverage policy v1'
    $v1.Replace('mutationScore: 98', 'mutationScore: "invalid"') | Set-Content -LiteralPath $source
    Reject { & $convert -SourcePath $source } 'Invalid coverage policy v1'
    'version: [' | Set-Content -LiteralPath $source
    Reject { & $convert -SourcePath $source } 'Invalid coverage policy YAML'
    "$v1`n---`nversion: 2" | Set-Content -LiteralPath $source
    Reject { & $convert -SourcePath $source } 'exactly one YAML document'
    $v1.Replace('version: 1','version: 8') | Set-Content -LiteralPath $source
    Reject { & $convert -SourcePath $source } 'source must be version 1'
    'Policy migration regression tests passed.'
}
finally {
    foreach ($path in $source, $candidate, $report) {
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
    }
    Remove-Item -LiteralPath $work.FullName
}
