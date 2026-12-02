---
name: requirements-engineering
description: Author or review EARS requirements and acceptance criteria for software changes, including readiness, risk-based formal verification, and handovers to architecture and model-based test design.
license: CC-BY-4.0
---

# Requirements engineering

Use repository instructions and the assigned role to determine scope and ownership. The requirements reviewer returns findings and structured requirements to the primary agent. The primary persists approved project artifacts.

1. Read the request, prior decisions, and repository evidence. Separate obligations from proposed mechanisms. Send consequential unresolved decisions to the primary with the impact of each answer.
2. Write singular EARS obligations with stable IDs. Define observable success, prohibited effects, and evidence for acceptance using the [authoring guide](references/prd/ears-acceptance.md) and [quality checks](references/_shared/atomicity-checklist.md).
3. Apply the [verification and handover guide](references/verification-handover.md) for risk-based model selection, coverage policy, and downstream inputs. Include requirements outside formal scope.
4. Use the [v2 schema](schemas/requirements-v2.schema.json) and [draft template](templates/requirements.json) for new artifacts. Follow an established project contract where one exists. See [authentication](examples/authentication.json) and [transactional outbox](examples/transactional-outbox.json) for worked examples.

5. Run the deterministic validator before handing off an artifact. See [validation and evolution](references/validation-and-evolution.md) for commands, compatibility, and stale evidence checks.

For shared policy and evidence contracts use `verification-governance`; retain the requirements-specific validator and its v1/v2 compatibility. The canonical policy template is in that skill.

See [upstream attribution and license](NOTICE.md).

## Feature-scoped artifacts

For feature-first projects, use the primary agent’s resolved feature context and the verification-governance `references/feature-context.md` contract. Keep outputs in the owning feature directory; keep the project root and coverage policy unchanged. Reference authoritative shared artifacts rather than copying them. Carry the resolved context, requirements view and all source dependency hashes in applicable evidence and handovers. Do not independently edit generated requirements or regenerate upstream artifacts without routing changes to their owner. Legacy projects without a feature index retain their existing paths.
