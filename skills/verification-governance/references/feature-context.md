# Feature-scoped engineering artifacts

The primary owns `engineering/feature-index.json` and the registered `engineering/features/<id>-<slug>/feature.json` files. Use the existing schemas and templates. Manifest requirements, architecture, model and evidence paths are relative to the feature directory. Shared paths and index entries are project-relative. Dependencies are registered feature IDs. Shared requirements point to authoritative files under `engineering/shared/`.

After authoring and validating requirements, run the resolver.

```powershell
& "$governance/scripts/Resolve-FeatureContext.ps1" -ProjectRoot $root -FeatureId PROD-03 -WriteArtifacts
```

The generated compatibility view `resolved/requirements.json` retains all active and retired records, acceptance IDs, questions and property intents. `resolved/feature-context.json` owns the dependency and provenance map. Both files are derived. Regenerate after authoritative input changes. Record the context, view and every context `inputs` entry in applicable manifests, plans and handovers. Pass the compatibility view to existing single-document consumers. Pass the project root even when working within a feature.

## Requirement responsibility

Existing manifests continue to inherit complete transitive requirements. The default verification responsibility is consumer-scoped. A feature can explicitly request an owner or system responsibility for an inherited requirement only if the feature that owns the authoritative requirements record permits that scope. This changes which scope verifies the requirement. The requirement remains visible to all downstream consumers and remains subject to dependency or release acceptance.

The authoritative owner can add a `requirementScopes` entry. The consuming manifest can add a matching `inheritedRequirementScopes` entry. Each entry has these fields.

```json
{
  "requirementId": "AUTH-01-PROVISION",
  "scope": "owner",
  "rationale": "The release operator verifies key provisioning."
}
```

When supplied, `inheritedRequirementScopes` must enumerate every active inherited ID reachable directly or transitively, including those still assigned to the consumer. Use `consumer`, `owner` or `system`. Local requirements always remain consumer-scoped within their own feature. Critical and explicitly security-driven requirements must remain consumer-scoped. Shared requirements use consumer responsibility until an authoritative shared-scope contract exists. Moving a requirement does not imply that any evidence has passed. An intermediate feature does not implicitly move the next feature's responsibility.

The resolver checks manifest schemas, ownership uniqueness across active and retired IDs, references, cycles, duplicate scope assignments, missing assignments and unsupported moves. The context records each active ID's scope, rationale, authoritative path and feature owner. Apply mandatory acceptance at the appropriate scope and require unresolved owner or system evidence before release.

## Versions and reproducibility

Context v2 is the default. It records direct dependencies and the relevant dependency graph, manifest mappings, exact-byte source hashes, and configured model and evidence references. A model artifact is hashed as an input. An evidence artifact is a pointer for phase-specific validation because evidence is usually produced after context generation. The resolver validates the complete registry for cycles and duplicate ownership, but only hashes manifest mappings and inputs in the relevant dependency closure. An unrelated registration can therefore leave v2 context bytes unchanged.

The writers emit UTF-8 without a BOM and use LF for derived JSON. The verifier recomputes both artifacts and compares v2 bytes. Rehashing an edited derived file does not establish provenance. Keep authoritative inputs exact. Use checkout attributes to pin newline choices where evidence must travel across platforms.

Existing context v1 can still be checked. Legacy contexts retain the feature-index hash and their platform-generated newline choices. Use `-ContextVersion 1` only for compatibility with legacy manifests. Context v1 supports neither explicit responsibility nor configured model and evidence paths. Moving to v2 regenerates the compatibility view and context, so revalidate dependent evidence against the new inputs.

## Impact and reuse

`Get-FeatureImpact.ps1` accepts canonical project-relative changed paths, known requirement IDs, and earlier exact SHA-256 digests. It resolves current feature dependencies and reports affected requirement and property intent IDs, configured model and evidence references, and the status of the saved context. Deleted or undeclared paths can be reported with canonical spelling. Existing paths must resolve to canonical file identities.

The summary `impact` remains `direct`, `dependency`, `potential`, `blocked`, or `no-declared-impact`. Inspect the accompanying `impactReasons` for concurrent causes.

- `feature-owned` comes from the owner's manifest declarations for requirements, architecture and models, or from the manifest itself. A feature-owned model change is direct for its owner.
- `direct-dependency` and `transitive-dependency` distinguish immediate dependencies from inherited ones deeper in the resolved graph. `shared-artifact` identifies shared references, and `policy` identifies the root coverage policy. These causes block reuse under dependency impact even when no direct change occurred.
- `unknown-artifact`, `unknown-requirement`, `evidence-changed`, and `saved-context-stale` describe conservative causes. `context-unavailable` means the dependency context could not be resolved and reuse is blocked.

Reasons retain the artifact path, kind, owner feature ID and changed requirement ID where applicable. A direct cause wins summary priority while any dependency or potential causes stay visible in the reason list.

A current context with no declared impact still needs phase-specific evidence review. Confirm original producer and source revision, acceptance scope, policy, source and test inputs, execution configuration, tool versions and environment from the original evidence. Reuse by reference after verifying freshness and scope completeness. Prior context versions, moved records and unchanged requirement IDs do not by themselves establish reuse eligibility.
