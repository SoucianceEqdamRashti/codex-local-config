---
name: model-trace-replay
description: Translate Quint ITF traces and TLC counterexamples into implementation test obligations with explicit action, observation and schedule mappings.
---

# Model trace replay

1. Preserve raw traces and verify source revision, exact artifact hashes, tool version, command, optional seed and property references. Read [formats and mappings](references/formats.md) and [integration](INTEGRATION.md).
2. Select applicable counterexamples first, then critical invariants, failure and recovery paths, high-risk transitions and races. Include representative successful paths. Choose traces that add a required observation or schedule.
3. Build a replay bundle from the templates. Annotate each finite transition with its reviewed formal action. Classify control and observation boundaries. Define independent expected observations and feasible checkpoints. Record alternatives and blockers for gaps.
4. Run `scripts/Test-Replay.ps1 -ProjectRoot $root -Bundle $bundle`. Use `-Normalize` when a consumer needs uniform state indices. Keep the original trace alongside the derived record.
5. Hand approved replay obligations to test design and integration test owners. The executor records actual operations, barriers, observations and results through the replay evidence and shared governance contracts.

## Feature-scoped artifacts

For feature-first projects, use the primary agent’s resolved feature context and the verification-governance `references/feature-context.md` contract. Keep outputs in the owning feature directory; keep the project root and coverage policy unchanged. Reference authoritative shared artifacts rather than copying them. Carry the resolved context, requirements view and all source dependency hashes in applicable evidence and handovers. Do not independently edit generated requirements or regenerate upstream artifacts without routing changes to their owner. Legacy projects without a feature index retain their existing paths.
