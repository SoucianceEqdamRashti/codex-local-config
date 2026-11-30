---
name: verification-governance
description: Validate project coverage policy, artifact hashes, verification evidence and specialist handovers for risk-based formal verification and model-based testing.
---
# Verification governance
Use the project-root coverage-policy.yaml. For new projects propose the template for approval; never approve on behalf of the user. Apply only relevant gates. Read [contracts](references/contracts.md) before producing or consuming evidence. Run the scripts against the actual project root; pass required dependencies from the phase contract. Missing tools or evidence are not success. Validate specialist results independently; these scripts validate structure, freshness and basic gate consistency, not semantic correctness or completeness. Preserve requirements validator compatibility through the top-level inputs map. Do not silently change thresholds or hashes to make gates pass.
