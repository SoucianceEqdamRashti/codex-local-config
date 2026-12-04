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

For feature-first projects, use the feature's requirements.md and the approved root coverage-policy.yaml. Record the assigned scope, decisions and relevant native evidence in pr-review.md. Follow direct links to authoritative inherited requirements. Keep required formal source and native configurations with their owning feature.
