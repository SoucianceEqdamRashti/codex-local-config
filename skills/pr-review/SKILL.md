---
name: pr-review
description: Maintain the shared pr-review.md and derive a concise pr-summary.md from current verification and review.
---

# PR review

The primary assigns sections and integrates reviewers' findings in pr-review.md. Resolve authoritative requirements.md, approved policy, scope, risk and inherited dependencies. Freeze exact native checks before execution. Reviewers contribute architecture decisions, design and critical behavior, native outcomes, limitations and acceptance findings through this document.

## Mutation verification

Include this table in every feature review, using the owning feature’s evidence when a campaign is shared. Use pending, blocked or inapplicable with a reason when no result exists. Preserve historical results under their original scope and policy.

| Scope | Required threshold | Actual score | Killed | Survived | Uncovered | Timed out | Critical results | Acceptance |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |

For every reported survivor, record file, line and mutation ID, original and mutated behavior, the best-supported explanation, business and technical significance, and a prioritized recommendation. Classify it as a genuine test weakness, potential equivalence, unspecified behavior, tooling limitation or unresolved. Label hypotheses as such. Explicitly choose whether to strengthen a test, clarify a requirement, investigate tooling or retain the survivor. Use the native report and exact critical attribution, and avoid test assertions aimed only at the score. Apply the shared troubleshooting limits and skip low-value investigations when the acceptance criteria are met.

Prefer a validated test-host cache boundary for EF model mutations. Use fresh workers for the exceptional lifecycle cases described in the testing skill.

## PR summary template

Use these seven headings in this order for every feature, independent of language, technology or repository. Keep one `pr-summary.md` in the authoritative feature directory. The primary integrates specialist findings, updates the summary in place and checks the links. The shared `pr-review.md` retains detailed evidence, history and rationale.

```markdown
# <Feature> PR summary

[Requirements](requirements.md) · [Shared review](pr-review.md)

## Requirements

<Original business outcome and the acceptance criteria a reviewer needs.>

## Implementation

<Delivered behavior, consequential design decisions and relevant integrations.>

## Verification results

| Verification technique | Executed scope/count | Result | Status |
| --- | --- | --- | --- |
| <Technique actually executed> | <Verified scope or count> | <Observed result and evidence link> | <Passed, Failed, Reused — passed, Reused — failed, or Evidence unavailable> |

## Mutation results

| Scope | Required threshold | Actual score | Killed | Survived | Uncovered | Timed out | Critical mutation detection |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| <Applicable executed campaign or attributed subset> | <Approved threshold and scope> | <Observed score> | <Count> | <Count> | <Count> | <Count> | <Required behavior, outcome and evidence> |

## Surviving mutations

| File and line | Mutation ID | Original code | Mutated code | Likely reason for survival | Priority | Recommendation |
| --- | --- | --- | --- | --- | --- | --- |
| <Location in the measured source> | <Native ID> | <Relevant expression> | <Exact replacement> | <Confirmed finding or hypothesis> | <Engineering priority> | <Investigate, test, simplify or retain, with rationale> |

## Outstanding limitations and risks

<Only unresolved items, practical consequences and any pending or unavailable verification.>

## Acceptance decision

<Passed, failed, pending or inapplicable gates. State local acceptance and outstanding external dependencies explicitly.>
```

Include the applicable techniques that actually ran, for example formal verification, formal mutation, unit, integration, property-based, combinatorial, concurrency, security and implementation mutation. Mark reused results, with the original scope or revision when it matters. Record pending or unexecuted work in limitations or acceptance. Mark executed work whose evidence is unavailable without inventing a verdict. Identify overlapping test counts and shared campaigns. Use exact native evidence or the owning feature's linked result.

When a branch preview is applicable, link the CI run summary for the exact revision. Include preview liveness, dependency health and authentication outcomes among the executed verification results. Record a skipped or blocked preview under limitations or acceptance when it affects the decision.

Keep the mutation and survivor headings when there was no applicable campaign or no survivor. State why, or point to the owning feature's shared results. For an attributed subset, identify the aggregate gate and distinguish subset findings from the campaign score and acceptance. Use an em dash where a count is inapplicable or unavailable and explain the gap. Keep each applicable survivor's original and mutated code concise. Distinguish evidence from hypotheses and recommend an action based on engineering impact.

Write for a pull request reviewer. Present the final applicable implementation and verification. Include an earlier decision only when it still governs acceptance. Omit routine troubleshooting, tooling development and archive administration. Preserve historical dispositions in the review. Never claim an unexecuted verification passed.
