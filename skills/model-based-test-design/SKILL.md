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

## Integration test boundaries

Estimate container lifecycle, database provisioning, migration and host startup separately from test execution when choosing boundaries or a mutation subset. Prefer a pure boundary for independent logic. Retain the real engine, application host or concurrent actors when the obligation depends on their behavior. A shared server with isolated per-case databases can preserve that boundary while reducing setup cost. Keep historical-schema, server-wide and multi-instance obligations explicit. Benchmark representative cases under equivalent runner and parallelism settings, and preserve the original obligations, assertions and thresholds.

For initialization-sensitive obligations, identify the owner and lifetime of state, the first construction boundary, and the observable change a test must detect under a cold worker. Hand the exact executable cases and architectural rationale to the native mutation planner for independent classification. Budget additional startup and coverage collection for the selected candidates.

## Temporal obligations

Map each deadline, retry, polling interval and elapsed-time rule to its clock owner and observable outcomes just before and at the boundary. Include cancellation, late results and recovery where applicable. Specify an explicit readiness gate and independent real-time watchdog for fake-time schedules. Keep real database-clock and concurrency obligations when leases, claim fencing or durable timestamps depend on the database.

## Required executable cases

Carry each applicable obligation into the implementation handover with its requirement IDs and assigned verification scope. Freeze the required executable case inventory from the design, source declarations and runner identity rules before evaluating execution results. Give distinct stable selectors to parameterized rows and list every fact or theory case required for a combined obligation. Record applicability decisions with the authoritative scope, including obligations verified by an owner or a deployed system.

## Feature-scoped artifacts

For feature-first projects, use the feature's requirements.md and the approved root coverage-policy.yaml. Record the assigned scope, decisions and relevant native evidence in pr-review.md. Follow direct links to authoritative inherited requirements. Keep required formal source and native configurations with their owning feature.
