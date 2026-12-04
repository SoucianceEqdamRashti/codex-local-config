---
name: concurrency-testing
description: Design and verify deterministic concurrency schedules for shared state, transactions, authorization, idempotency, and message processing.
---

# Concurrency testing

Read the approved obligations, project coverage policy and [schedule reference](references/schedules.md). Identify the actors, shared state, atomicity boundary, synchronization points and durable observations. Require a bounded, reproducible schedule for every applicable critical race. Report infeasible schedules and route unresolved obligations to test-design.

Use [INTEGRATION.md](INTEGRATION.md) for executable examples and evidence handover.

## Feature-scoped artifacts

For feature-first projects, use the feature's requirements.md and the approved root coverage-policy.yaml. Record the assigned scope, decisions and relevant native evidence in pr-review.md. Follow direct links to authoritative inherited requirements. Keep required formal source and native configurations with their owning feature.
