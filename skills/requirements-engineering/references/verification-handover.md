# Verification applicability and handovers

Read the project-root `coverage-policy.yaml` before selecting applicable verification and test-design gates. Record its project-relative path, SHA-256 of the actual bytes, and approval state. Escalate a missing or unapproved policy through the primary when relevant to a gate. Keep policy thresholds in the policy. A requirements readiness decision and verification gate status are separate.

## Decide per requirement or interacting set

| Risk signal | Question to ask |
| --- | --- |
| Concurrency and shared state | Which actor interleavings can lose updates, expose stale decisions, or break isolation? |
| Distributed consistency | Which observations may lag and when must replicas or downstream consumers converge? |
| Security | Can a change of identity, permissions, or configuration allow access across a boundary? Which protected effects must never occur? |
| Atomicity | Which effects must become durable together and what may observers see during a partial failure? |
| Failure and recovery | What survives timeout, crash, retry, restart, or duplicate delivery? Under which assumptions must progress resume? |

Use `candidate` when a meaningful state, transition, or interleaving question merits bounded analysis. Record the risk and property intent in business terms. Use `not-selected` when direct evidence covers the behavior adequately and record that evidence route. Use `pending` when a consequential decision prevents selection, linking the open question in the rationale. Classify impact and explain plausible failure conditions. Treat modeling candidacy and risk severity as separate judgments.

Give each property intent a stable ID, natural-language statement, and classification. Use `safety` for forbidden states or effects, `liveness` for progress, or `unspecified` where the classification remains open. The formal-modeler owns formal expressions and implementation. Frame progress with explicit conditions and any approved time bound. Distinguish assumptions about the environment from guarantees of the system. Leave model decomposition, fairness, and bounds to the downstream specialists. Recommend literate Quint for appropriate new candidates under the project workflow. Preserve native TLA+ where an existing model or unsupported semantics warrant it. Keep implementation acceptance evidence for every requirement.

## Transfer through the primary

Record readiness and the specialist assignment in the feature's pr-review.md. Include producer, consumer, input revisions or hashes, proposed output locations, status, assumptions, limitations, blockers, and applicable gate evidence. Attach the approved requirements revision and applicable policy evidence. Refer to requirement, criterion, and property intent IDs instead of copying their normative text into downstream artifacts.

| Consumer | Send | Expected return to the primary |
| --- | --- | --- |
| Architect | Requirement IDs, actors, trust boundaries, shared and durable state, required atomicity, failure effects, and unresolved decisions | ID-linked decisions about ownership, transactions, isolation, interleavings, recovery, and observables. Distinguish architecture choices from unresolved business semantics. |
| Formal-modeler | Candidate IDs and exclusions, approved architecture, state and event vocabulary, prohibited and temporal outcomes, assumptions, and proposed observable boundaries | Property and requirement mappings, artifact and backend references, checked bounds, verification results, counterexamples, and limitations. |
| Test-design | All approved IDs and criteria, approved architecture, verification artifacts where available, and known observation constraints | ID-linked obligations, independent expected outcomes, feasible partitions and schedules, trace mappings where applicable, and design evidence. |

A blocking question pauses only the affected handover scope. Downstream evidence may expose a gap. Send it to the primary for disposition against the approved requirement.
