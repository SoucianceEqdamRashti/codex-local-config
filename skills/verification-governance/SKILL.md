---
name: verification-governance
description: Validate project coverage policy, artifact hashes, verification evidence and specialist handovers for risk-based formal verification and model-based testing.
---
# Verification governance
Use the project-root coverage-policy.yaml. For new projects propose the template for approval; never approve on behalf of the user. Apply only relevant gates. Read [contracts](references/contracts.md) before producing or consuming evidence. Run the scripts against the actual project root; pass required dependencies from the phase contract. Missing tools or evidence are not success. Validate specialist results independently; these scripts validate structure, freshness and basic gate consistency, not semantic correctness or completeness. Preserve requirements validator compatibility through the top-level inputs map. Do not silently change thresholds or hashes to make gates pass.

Run `Test-WorkflowReadiness.ps1` once for applicable phases. Share its root-cause findings with specialists. Use `Convert-CoveragePolicy.ps1` to prepare a pending v2 candidate from v1. Keep schema, exact input hashes and consumer usability separate from approval. Use `Test-AgentHandover.ps1 -StructureOnly` for preflight artifact checks. See [verification snapshots](references/verification-snapshots.md) for execution isolation and artifact lifecycle.

See the [migration guide](references/migrate-existing-workflow.md) for contract compatibility and the [integration fixture](references/workflow-integration.md) for tested acceptance and evidence reuse boundaries.

Use the [canonical path and diagnostic contract](references/diagnostics-and-artifact-identity.md) for machine-readable failures and serialized artifact references.

## Feature-scoped artifacts

For feature-first projects, use the primary agent’s resolved feature context and the verification-governance `references/feature-context.md` contract. Keep outputs in the owning feature directory; keep the project root and coverage policy unchanged. Reference authoritative shared artifacts rather than copying them. Carry the resolved context, requirements view and all source dependency hashes in applicable evidence and handovers. Do not independently edit generated requirements or regenerate upstream artifacts without routing changes to their owner. Legacy projects without a feature index retain their existing paths.
