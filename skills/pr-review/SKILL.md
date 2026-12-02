---
name: pr-review
description: Generate or refresh a feature-root pr-review.md and suggested pull request description from current authoritative feature evidence and the actual source diff. Use for feature closeout or when asked to prepare an evidence-based PR review.
---

# PR review

The primary agent writes `pr-review.md` at the resolved feature root using the [review template](templates/pr-review.md). Aim for a 5–10 minute read. Summarize decisions and residual risk first, and link to supporting detail.

1. Resolve the project and feature roots, requirements and their owners, current source diff, approved policy, and latest official acceptance. Identify the base revision, exact source snapshot for uncommitted changes, policy version and hash, and evidence freshness. Use current verified evidence where its inputs and scope still match.
2. Read the authoritative requirements, acceptance criteria, architecture and changed files, formal model and verification, test design, execution, security findings, mutation ledger, and scoped closeout decisions. Reconcile conflicting results explicitly. Label earlier evidence by its scope or revision. Preserve unresolved, failed, excluded and pending results.
3. Place a compact verification dashboard immediately after the executive summary. Use authoritative outcomes and elapsed times, with the measurement boundary where it matters. Distinguish design from execution, tests from cases, and recorded executions from reused evidence. Keep official and conditional mutation results separate, and identify the approval and admission conditions behind any projection.
4. Describe each surviving or unresolved mutation with enough source, transformation and behavioral detail to guide review. Keep full fragments collapsible. Explicitly label mutation realism, underlying risk relevance, confirmed production defect status and recommended reviewer action. Summarize reviewed exclusions separately. Trace the supported history of corrections across historical and current artifacts, separating application defects, test deficiencies and tooling limitations.
5. Give every independent acceptance gate its own row. Explain any difference between feature lifecycle metadata and scoped verification acceptance. Keep dependency, system release and human PR approval separate. Validate every relative Markdown link and reported metric. Retain the failed, missed and unresolved section even when empty. Draft a concise suggested PR description that links to `pr-review.md`.

The review is derived from existing specialist outputs. Requirements, evidence, and official acceptance remain under their authoritative owners.
