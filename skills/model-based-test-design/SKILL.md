---
name: model-based-test-design
description: Derive traceable risk-based test obligations from requirements, formal models and counterexamples.
---
# Model-based test design
Read approved requirements, architecture, applicable model verification and root coverage policy. Use verification-governance for policy and evidence validation. Identify feasible input partitions, boundaries, constrained t-way combinations, properties, required transitions and relevant schedules. Include unmodelled requirements and applicable counterexamples. Use independent expected outcomes, stable obligation IDs and traceability. Measure feasible coverage with a deterministic tool; do not claim a gate passed without execution. Hand off test-plan.json and cases/properties/sequences to dotnet-tester; report missing tooling and uncovered obligations. The local policy template is a compatibility copy; canonical source is verification-governance/templates/coverage-policy.yaml. Detailed test-design schemas and combinatorial generation tooling remain to be implemented; do not invent evidence.
