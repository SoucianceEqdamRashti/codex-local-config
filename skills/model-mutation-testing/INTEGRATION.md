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

Run [Invoke-QuintMutation.ps1](scripts/Invoke-QuintMutation.ps1) with a project root, mutation plan, fresh output, Node executable and Quint CLI entrypoint. In the existing plan schema, verificationPlan points to the literate manifest for this runner. Use manifest action and property IDs and approved property-intent IDs. Each edit matches one literal in an isolated copy of the authoritative Markdown. Re-extraction must preserve the output inventory and change generated source. The pinned TLC wrapper runs each property separately and preserves raw counterexamples in logs. The shared mutation report records actual attribution and separates campaign status from project compliance.

## Evidence and gate ownership

The native adapter validates the policy through verification-governance, including eligibility for native language from formalModeling. It applies the formalVerification critical-detection rule, isolates baselines, preserves unresolved classifications and records counterexamples. Exact input SHA-256 hashes, commands and tool versions are retained under the shared evidence contract for native checker runs. Execution compliance remains pending for approval, validated handovers, disposition and review across iterations. The campaign status does not represent whole-project policy compliance. Preserve reports, checker evidence and any review records in the handover and use governance validators for freshness.

Map counterexamples to observable test obligations with independent assertions. The outbox fixture's disabled publisher allows a committed row to remain pending on a stuttering loop. Test design can derive an obligation to observe durable pending work across a controllable publisher outage and eventual dispatch after recovery if those actions and timing exist in the architecture. The fixture abstracts crashes and acknowledgement, so an exact implementation replay requires additional mappings.
