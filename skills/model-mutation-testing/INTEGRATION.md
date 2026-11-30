# Model mutation integration

## Native TLC

Run PowerShell 7.4+ with a pinned TLC jar and verification-governance dependencies. Place the [mutation plan](schemas/mutation-plan.schema.json) and the referenced TLA verification plan under the project root.

```powershell
& ./scripts/Invoke-ModelMutation.ps1 -ProjectRoot $project -Plan 'engineering/models/mutations.json' `
    -Output 'engineering/verification/mutation-run-01' -Jar $tlcJar -JarSha256 $reviewedPin
```

Each obligation names the affected action, requirement IDs, property-intent IDs and checked property IDs. A reviewed literal replacement must match exactly once in the main native module. Preserve properties, helpers used by independent oracles, and all configuration. The runner stages a separate project for each mutation. Compare baseline and mutant hashes and retain staged modules and logs. A baseline failure leaves the mutations unexecuted. Use distinct runs for edits requiring different cfg files. The [four fixture plans](examples) target the native [fixture models](../tla-modeling/examples/fixture/FIXTURE.md).

Use a project-relative review evidence file for an equivalent mutation or exclusion. Validate the [report schema](schemas/mutation-report.schema.json) and verify both hash maps. Automation should inspect obligationStatus and policyStatus from the report. The PowerShell process exit code indicates script execution.

## Quint and literate source

Use [quint-modeling](../quint-modeling/SKILL.md) and [quint-lang](../quint-lang/SKILL.md) for source and backend decisions. Copy the authoritative literate source and its imports, apply each reviewed edit to that copy and re-extract deterministically. Record original, mutated and generated hashes and compare the unchanged check configuration. Run the same pinned Quint typecheck and verification backend as the baseline with matching flags, temporal formulas and bounds. Preserve the actual structured result and raw traces, then apply the same classification and review rules. This is a documented workflow. The native script does not invoke Quint or edit generated artifacts.

## Evidence and gate ownership

The native adapter validates the policy through verification-governance, including eligibility for native language from formalModeling. It applies the formalVerification critical-detection rule, isolates baselines, preserves unresolved classifications and records counterexamples. Exact input SHA-256 hashes, commands and tool versions are retained under the shared evidence contract for native checker runs. Execution compliance remains pending for approval, validated handovers, disposition and review across iterations. The campaign status does not represent whole-project policy compliance. Preserve reports, checker evidence and any review records in the handover and use governance validators for freshness.

Map counterexamples to observable test obligations with independent assertions. The outbox fixture's disabled publisher allows a committed row to remain pending on a stuttering loop. Test design can derive an obligation to observe durable pending work across a controllable publisher outage and eventual dispatch after recovery if those actions and timing exist in the architecture. The fixture abstracts crashes and acknowledgement, so an exact implementation replay requires additional mappings.
