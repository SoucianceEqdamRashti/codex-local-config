---
name: model-mutation-testing
description: Assess formal-property strength with reviewed model mutations, isolated baseline and mutant verification, trace attribution, and policy-aware reporting.
---

# Model mutation testing

Use [the catalogue](references/mutations.md) to derive mutations from approved risks, recorded actions and independent property intents. Select a plausible defect and a feasible witness for each critical obligation. Validate the original model first and retain its exact inputs and policy hash. Run each reviewed edit in isolation and classify the outcome from the actual checker and trace.

Use [INTEGRATION.md](INTEGRATION.md) for native TLC execution and the Quint workflow. Use the [plan schema](schemas/mutation-plan.schema.json), [template](templates/mutation-plan.json) and [examples](examples) for the mutation contract. Escalate surviving critical defects and unexplained checker outcomes. Review equivalent mutations and exclusions before using them in gate decisions.

## Feature-scoped artifacts

For feature-first projects, use the primary agent’s resolved feature context and the verification-governance `references/feature-context.md` contract. Keep outputs in the owning feature directory; keep the project root and coverage policy unchanged. Reference authoritative shared artifacts rather than copying them. Carry the resolved context, requirements view and all source dependency hashes in applicable evidence and handovers. Do not independently edit generated requirements or regenerate upstream artifacts without routing changes to their owner. Legacy projects without a feature index retain their existing paths.
