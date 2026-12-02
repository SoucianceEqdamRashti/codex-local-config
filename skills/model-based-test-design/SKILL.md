---
name: model-based-test-design
description: Derive traceable risk-based test obligations from requirements, formal models and counterexamples.
---
# Model-based test design

1. Establish the project root and validate structured EARS requirements, architecture, model manifests, formal verification, mutation evidence and the root coverage policy. Read [INTEGRATION.md](INTEGRATION.md) for hashes, upstream contracts and handover.
2. Inventory coverage targets independently of candidate tests. Include requirements outside formal modelling. Follow the [selection and oracle guidance](references/method.md) for input partitions, boundaries, properties, transitions, races, failures and applicable counterexamples.
3. Use the versioned schemas and templates to write the plan and typed obligation records. Each record links stable targets to independently sourced Arrange, Act and Assert steps with expected observable effects.
4. Run `scripts/Measure-TestDesign.ps1 -ProjectRoot $root -Plan $plan` under PowerShell 7.4+. Use `-SuggestRows` to seed exhaustive or constrained t-way obligations. Author the concrete stimuli and oracles before crediting those rows. Review gaps and repeat within the policy budget. Persist the report with design evidence.
5. Hand the approved plan, mappings and report to the primary and dotnet-tester. The tester maps cases to executable tests and reports RED/GREEN evidence. The dotnet-coder implements the approved behavior. This skill produces design obligations and coverage, with implementation results recorded by their producers.

## Feature-scoped artifacts

For feature-first projects, use the primary agent’s resolved feature context and the verification-governance `references/feature-context.md` contract. Keep outputs in the owning feature directory; keep the project root and coverage policy unchanged. Reference authoritative shared artifacts rather than copying them. Carry the resolved context, requirements view and all source dependency hashes in applicable evidence and handovers. Do not independently edit generated requirements or regenerate upstream artifacts without routing changes to their owner. Legacy projects without a feature index retain their existing paths.
