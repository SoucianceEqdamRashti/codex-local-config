# Validation and requirements evolution

## Validate locally

Use PowerShell 7.4 or later. Policy checks on an existing YAML file require the `powershell-yaml` module, tested with 0.4.12. Make the module available on `PSModulePath` before running those checks. The validator fails explicitly if the parser is missing. Schema, EARS, and ID checks without a policy file do not need the module.

Run these commands from the skill folder. For project artifacts, supply the Git repository root or the explicitly established non-Git project root.

```powershell
pwsh -NoProfile -File ./scripts/Test-Requirements.ps1 -Path ./templates/requirements.json
pwsh -NoProfile -File ./scripts/Test-Requirements.ps1 -Path ./examples/authentication.json -Illustrative
pwsh -NoProfile -File ./scripts/Test-Requirements.Tests.ps1
```

For a project with an applicable policy, pass `-ProjectRoot`. Pass `-RequireApprovedPolicy` for a gate that requires approval. An accurate missing or unapproved declaration reports a pending gate during ordinary artifact validation. The gate switch rejects either state. A real model candidate cannot declare policy inapplicable. For other workflows, follow the project policy and use the gate switch when applicable. Example documents declare `illustrative: true`, require `-Illustrative`, and cannot be used to pass a gate or verify evidence.

The validator checks schema conformance, ID uniqueness across record types, question and retirement references, readiness, property intent shape, EARS clause agreement, and applicable policy identity and approval. Blocking questions must be linked to affected requirements. Pending model applicability requires a linked blocking question. Source references can be decision labels or external sources, so they receive structural checks only.

Semantic review still determines whether the requirements capture stakeholder intent, the response is observable and sufficient, the assigned pattern reflects the business condition, risk and property classifications are justified, and the proposed evidence can verify the outcome.

## Structured EARS and migration

The [v1 schema](../schemas/requirements.schema.json) remains supported for versioned v1 files. It retains string-valued property intent and receives a basic statement-pattern check. The [v2 schema](../schemas/requirements-v2.schema.json) is the default for new files. Existing unversioned, project-specific artifacts retain their established contract. Migrate explicitly when consumers are ready.

In v2, `earsClauses.response` is the action after `shall`, without the final period. Keep `system` as the grammatical subject. Supply the qualifier named by the pattern: none for ubiquitous, `trigger` for event-driven, `state` for state-driven, `unwantedCondition` for unwanted behavior, or `feature` for optional features. A combined pattern uses at least two qualifiers. A trigger and an unwanted condition belong in separate statements.

Render the statement in feature, state, trigger or unwanted-condition order. Use `Where`, `While`, `When`, and `If` at the start and lowercase qualifiers after the first. Separate qualifiers by a comma and space, append a comma and space before the system, and insert `then` when an unwanted condition is present. For example, `While the relay is available, when an event is eligible, the Order service shall publish it.` The validator compares the complete rendered statement.

To migrate a v1 artifact, preserve requirement, criterion, and question IDs, add clauses, convert each property intent string to an object with a stable ID, statement, and classification, then add `illustrative` and `retiredRequirements` and set `schemaVersion` to 2. Review the rendered statements and revalidate the handover.

## Change, retire, and revalidate

- Preserve an ID when refining the same obligation. Give distinct new obligations new IDs. Record the approved delta and map changed requirement, criterion, and property IDs to their downstream consumers.
- Move retired requirements out of the active list. Keep their IDs in `retiredRequirements` with a reason and any active replacement IDs. Never reuse retired IDs. Preserve historical criterion and property IDs in the previous approved revision and change record.
- Each downstream handover records its input artifact revision or exact SHA-256. Use project-relative paths and exact-byte SHA-256 values in the existing `inputs` map when applying the validator. Include the approved requirements artifact and the applicable policy, plus the architecture, model, or test-design inputs the evidence actually depends on.
- Pass one or more downstream records via `-EvidencePath` and provide `-ProjectRoot`. The validator rejects omitted required inputs, missing paths, and changed hashes. Compare each dependent record in the chain, since checking one record only checks its declared inputs.
- Mark evidence stale when its inputs change. Review impacted architecture decisions, formal properties and trace mappings, test obligations, and executed results. Reverify affected claims against the new revision. For unaffected claims, document the impact review before transferring evidence. Replacing hashes alone supplies no new evidence.

The validator reports structural and freshness checks. It does not evaluate whether an evidence record declares every real dependency or whether the underlying verification passed.
