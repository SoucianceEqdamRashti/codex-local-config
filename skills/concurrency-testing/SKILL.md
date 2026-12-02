---
name: concurrency-testing
description: Design and verify deterministic concurrency schedules for shared state, transactions, authorization, idempotency, and message processing.
---

# Concurrency testing

Read the approved obligations, project coverage policy and [schedule reference](references/schedules.md). Identify the actors, shared state, atomicity boundary, synchronization points and durable observations. Require a bounded, reproducible schedule for every applicable critical race. Report infeasible schedules and route unresolved obligations to test-design.

Use [INTEGRATION.md](INTEGRATION.md) for executable examples and evidence handover.

## Feature-scoped artifacts

For feature-first projects, use the primary agent’s resolved feature context and the verification-governance `references/feature-context.md` contract. Keep outputs in the owning feature directory; keep the project root and coverage policy unchanged. Reference authoritative shared artifacts rather than copying them. Carry the resolved context, requirements view and all source dependency hashes in applicable evidence and handovers. Do not independently edit generated requirements or regenerate upstream artifacts without routing changes to their owner. Legacy projects without a feature index retain their existing paths.
