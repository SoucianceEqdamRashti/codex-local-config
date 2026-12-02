# Canonical paths and structured diagnostics

Serialized artifact references use exact on-disk spelling and project-relative forward slashes. The common resolver checks each directory entry, then rejects links and reparse points. Case-sensitive filesystems can retain distinct case spellings. Do not normalize references after admitting them into an evidence map. A boundary receiving filesystem paths can explicitly convert them to canonical references before staging, then reject duplicates.

Catch a governance failure in-process and use `Get-GovernanceDiagnostic $_` from Common.ps1. The structured record carries a stable code, severity, prose diagnostic, artifact, details and next action. The preflight associates it with affected phases. The version error includes actual and supported versions. The missing-section error lists top-level sections. CLI callers can request `Test-CoveragePolicy.ps1 -DiagnosticJson` to receive JSON on stdout on a known rejection. The command still fails and reports human-readable error output.

Historical application-local supplements can migrate their message checks to this pattern.

```powershell
try {
    & "$skills/model-based-test-design/scripts/Measure-TestDesign.ps1" -ProjectRoot $root -Plan $plan
} catch {
    $failure = $_
    $record = & { . "$skills/verification-governance/scripts/Common.ps1"; Get-GovernanceDiagnostic $failure }
    if (!$record -or $record.code -cnotin @('POLICY_VERSION_UNSUPPORTED','POLICY_REQUIRED_SECTION_MISSING','POLICY_APPROVAL_REQUIRED')) { throw }
    # Record official admission as blocked. Run independent measurements separately.
}
```

A successful diagnostic parse conveys the cause of the failed phase. It grants no policy or evidence acceptance. Keep historical artifact bytes and their original diagnostics unchanged.
