---
name: model-mutation-testing
description: Assess formal-property strength with reviewed model mutations, isolated baseline and mutant verification, trace attribution, and policy-aware reporting.
---

# Model mutation testing

Use [the catalogue](references/mutations.md) to derive mutations from approved risks, recorded actions and independent property intents. Select a plausible defect and a feasible witness for each critical obligation. Validate the original model first and retain its exact inputs and policy hash. Run each reviewed edit in isolation and classify the outcome from the actual checker and trace.

Use [INTEGRATION.md](INTEGRATION.md) for native TLC execution and the Quint workflow. Use the [plan schema](schemas/mutation-plan.schema.json), [template](templates/mutation-plan.json) and [examples](examples) for the mutation contract. Escalate surviving critical defects and unexplained checker outcomes. Review equivalent mutations and exclusions before using them in gate decisions.

## Feature-scoped artifacts

For feature-first projects, use the feature's requirements.md and the approved root coverage-policy.yaml. Record the assigned scope, decisions and relevant native evidence in pr-review.md. Follow direct links to authoritative inherited requirements. Keep required formal source and native configurations with their owning feature.
