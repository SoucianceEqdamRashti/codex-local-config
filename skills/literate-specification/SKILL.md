---
name: literate-specification
description: Author and validate architect-readable Markdown formal specifications with deterministic Quint or native TLA+ extraction, requirement traceability, model manifests, and governance evidence checks.
---

# Literate specification

Use approved structured requirements, architecture, and project coverage policy. Use Quint for new literate models where the selected backend supports the required semantics. Retain native TLA+ where appropriate. Formatter and language details belong in `quint-modeling`, `quint-lang`, or the native TLA+ tooling.

1. Copy the [specification template](templates/specification.md) and [manifest template](templates/model-manifest.json). Use the [authoring guide](references/authoring.md) for traceability, independent properties, and heading conventions.
2. Keep executable source in designated Markdown fences. Use [extraction](references/extraction.md) to create and check generated files.
3. Validate the manifest and evidence through the [integration contract](INTEGRATION.md). Run the actual backend and retain its results before reporting verification. The validator checks structure and declared evidence freshness.
4. See the [Quint authentication](examples/authentication.md) and [native TLA+ outbox](examples/transactional-outbox.md) illustrations.

## Feature-scoped artifacts

For feature-first projects, use the feature's requirements.md and the approved root coverage-policy.yaml. Record the assigned scope, decisions and relevant native evidence in pr-review.md. Follow direct links to authoritative inherited requirements. Keep required formal source and native configurations with their owning feature.
