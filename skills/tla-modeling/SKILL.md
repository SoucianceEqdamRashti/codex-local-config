---
name: tla-modeling
description: Design and verify native TLA+ models with TLC, including bounded concurrency, failure recovery, safety, liveness, fairness, and counterexample evidence.
---

# TLA+ modeling

Read approved EARS requirements, the architecture handover, and the project coverage policy. Use [the modeling guide](references/modeling.md) to select risks, define transitions and independent properties, and review bounds. Preserve the native source of an existing TLA+ model. Route new Quint work to [quint-modeling](../quint-modeling/SKILL.md) and consult [quint-lang](../quint-lang/SKILL.md) for its toolchain.

Use [the verification guide](references/verification.md) to run SANY and TLC against exact inputs. Review reachability, deadlocks, fairness and any limits before signing off a gate. Feed the verified baseline and property IDs to [model-mutation-testing](../model-mutation-testing/SKILL.md).

Use [INTEGRATION.md](INTEGRATION.md) for the input contract, evidence handoff, and relationship to literate specifications.

## Feature-scoped artifacts

For feature-first projects, use the feature's requirements.md and the approved root coverage-policy.yaml. Record the assigned scope, decisions and relevant native evidence in pr-review.md. Follow direct links to authoritative inherited requirements. Keep required formal source and native configurations with their owning feature.
