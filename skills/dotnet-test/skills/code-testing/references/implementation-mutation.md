# Implementation mutation testing

Use Stryker.NET after the normal baseline is green. Pin the tool in the application tool manifest and use a runner-compatible version. Run in an isolated checkout of the intended revision, with deterministic test data and a fixed SDK, configuration and source scope. Use separate report output per execution. From the fixture test project directory, with a compatible local tool restored:

```powershell
dotnet tool restore
dotnet stryker --config-file ../../templates/stryker-config.json
```

Adapt project, test projects, and mutation scope for the real feature. The template serializes mutation execution, runs the small fixture suite without coverage-based selection, and emits JSON. Configure per-scope thresholds from approved riskProfiles when scope matches a profile. Evaluate high-risk slices with their own denominators. Record exact scope, command, tool version, exit code and JSON hash. When Stryker's score differs from policy, use the policy denominator for the gate and keep the raw report.

For each mutant retain source revision, file and span, operator and replacement, report mutant ID, behavior, status, relevant obligation IDs, requirement IDs and killing test IDs if known. Confirm a critical mutation is detected by the appropriate executable assertion. If Stryker cannot generate an approved critical mutation, apply the controlled change in an isolated worktree, establish the unchanged baseline, run the targeted tests and verify restoration. A timeout, compile failure, or unrelated assertion never counts as detecting a critical mutation.

When bringing up a new runner, cross-check a known detectable boundary mutation against a direct run. If the instrumented run reports survival and the direct run fails on the expected assertion, retain both reports and block score acceptance until the discrepancy is resolved. The Counter fixture's sentinel replaces `amount <= 0` with `amount < 0`; `OBL-DET-01` should fail for zero.

Normalize killed, survived, no coverage, timed out and unresolved into the policy denominator. Compute killed divided by their sum. Review skipped or ignored tool statuses before granting exclusions. A reviewed equivalent or invalid mutant needs rationale, reviewer and revision. Treat actual tool failures as blocked evidence. Classify survivors by missing input, missing observation, unrelated scope, or review pending. Route gaps back to test-design and retain findings and outcomes. Preserve code coverage gates independently. Formal model mutation detection has a separate scope and denominator.

Use the [PowerShell scorer](../scripts/Measure-ImplementationMutation.ps1) after normalizing the report. Supply hashtable rows with `id`, `status` and boolean `critical`. Include `reviewer` and `reason` on equivalent or invalid exclusions. Include a row with `unresolved` for each missing critical obligation and reconcile row IDs with the approved inventory. Set `-Threshold` and `-RequireCritical` only from approved policy for that scope. A measured result supplies numerical evidence; the governance gate still requires baseline, execution provenance and inventory review.

[Stryker.NET configuration](https://stryker-mutator.io/docs/stryker-net/configuration/)
