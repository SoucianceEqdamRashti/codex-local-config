# Requirements and acceptance quality

Use the [individual-requirement characteristics](iso-29148-quality-attrs.md) to review necessity, appropriateness, clarity, completeness, singularity, feasibility, verifiability, correctness, and conformance. Use [Given/When/Then](given-when-then.md) when examples make an acceptance condition easier to verify.

## Review each obligation

1. **One behavior.** Split independent trigger actions and success and failure paths.
2. **Independent preconditions.** Split contexts when they change the expected behavior. Keep conditions that apply together.
3. **One observable result.** Separate effects that can fail independently. A composite result such as an HTTP response can include multiple fields.
4. **Decidable evidence.** Name the observation boundary and pass condition. Include persistence, audit, or other otherwise internal state when that state is part of the approved obligation and can be observed reliably.
5. **Measurable wording.** Replace vague quantifiers with an agreed measure, workload, or time bound. Record an unresolved question when a consequential threshold is unknown.
6. **Stable subjects.** Name who acts and which system responds. Preserve relevant actors and boundaries for interaction risks.
7. **Appropriate abstraction.** Describe the behavior and approved external contract. Keep implementation choices separate unless the decision is itself an approved constraint.

## Review the structured handover

Use stable, unique requirement, criterion, and question IDs. Keep IDs when refining the same obligation and avoid recycling retired IDs. Check that each question reference resolves, each criterion belongs to its parent requirement, and each result can be independently verified. JSON Schema checks structure. Verify ID uniqueness and cross-references separately.

Record evidence sources, assumptions, failure effects, and timing explicitly. Use empty lists where the field has no applicable entries. Explain which decisions block readiness and which assumptions are reversible. The template is a draft with replaceable sample text. The examples are illustrative and their policy status does not represent a real project's policy approval.

Adapted from the original Microsoft acceptance criterion atomicity checklist, copyright (C) Microsoft Corporation, licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
