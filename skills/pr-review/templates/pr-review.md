# <Feature ID> — <Feature name> PR review

## Executive summary

<Business objective, implemented scope, risk classification, base revision and verified source snapshot, approved policy version and hash, and evidence freshness. Highlight key verification metrics and outstanding findings.>

| Decision | Status | Evidence or open condition |
| --- | --- | --- |
| Feature-local acceptance | <status> | <evidence> |
| Dependency acceptance | <status> | <owner and evidence> |
| System release acceptance | <status> | <owner and evidence> |
| Human PR approval | <status> | <review decision or open action> |

<Explain any difference between the lifecycle recorded in the feature manifest and the scoped verification decisions.>

## Verification dashboard

| Verification | Observed outcome | Recorded duration | Evidence |
| --- | --- | --- | --- |
| <check> | <result and unit> | <elapsed time and measurement boundary, or unavailable> | <authoritative evidence> |

## Requirements

| Requirement | Behavior and acceptance criteria | Ownership and applicability | Verification | Source and evidence |
| --- | --- | --- | --- | --- |
| <stable ID> | <statement, relevant criteria and IDs> | <authoritative owner and local, inherited consumer, dependency-owned or system-owned> | <verified, partial, failed or pending> | <links> |

## Architecture and implementation

<Describe responsibilities, trade-offs, assumptions, dependencies and applicable transaction, concurrency and security boundaries. Add a compact Mermaid diagram when it clarifies the flow.>

| Changed production file | Responsibility | Review consideration |
| --- | --- | --- |
| <source link> | <change> | <decision or risk to verify> |

## Formal modelling

<Describe the state and transitions in plain language. Report explored states, model mutation results, and the bounds, assumptions and abstractions. Identify failed properties and counterexamples, limitations, and implementation checks for behavior outside the model. Link the literate specification, executable model and actual verification evidence. If formal modelling is inapplicable, state the rationale.>

| Property | Safety or liveness claim | Requirement IDs | Verification result and evidence |
| --- | --- | --- | --- |
| <property> | <claim> | <mapped IDs> | <observed result and link> |

## Test design and execution

<Cover all applicable categories. Consider unit, integration, security, property-based, combinatorial, concurrency, model-based replay, formal model mutation and implementation mutation. Use evidence for each count, identify created or modified tests separately from existing regressions, and flag reused evidence. Mark counts unavailable when the evidence lacks them. Results may overlap across rows. Counts with different units remain individual measurements.>

| Category | Unit | Created or modified | Executed | Passed | Failed | Skipped | Not executed | Threshold | Status and evidence |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| <category> | <methods, cases, evaluations, obligations, model states or candidates> | <count> | <count> | <count> | <count> | <count> | <count> | <condition> | <observed status and link> |

## Mutation verification

| Evidence path | Detected / denominator | Observed result and evidence |
| --- | --- | --- |
| Primary native Stryker | <count> | <status counts, score and evidence> |
| Targeted native recovery | <additional distinct count> | <campaigns and evidence> |
| Supplemental detections | <admitted count> | <evidence> |
| Unified policy measurement | <official count> | <score, approved threshold and evidence> |
| Critical obligations | <detected / mandatory> | <IDs, dispositions and evidence> |
| Reviewed exclusions | <count by reason> | <disposition and evidence links> |
| Survivors and unresolved | <counts and IDs> | <ledger and attribution links> |

<Explain denominator differences and exclusions. Break down detections by assertion, application exception, attributed timeout or nontermination, other native mechanism, or mechanism unavailable, as supported. State any conditional projections separately.>

## Failed, missed and unresolved verification

<List current failed tests or properties, surviving and unresolved mutations, uncovered obligations, outstanding security findings and blocked or pending verification. State which categories are clear where evidence establishes that.>

### <Candidate identity and source location>

<Repeat for each survivor or unresolved candidate. Show relevant original and mutated code, or concise excerpts with a link to the exact full transformation. Explain changed behavior, potential consequence, observed outcome, official disposition and why it was undetected or not admitted. Include governing requirements and critical obligations, where applicable, evidence links and reviewer action.>

| Reviewer assessment | Finding |
| --- | --- |
| Mutation realism | <plausibility of this exact change> |
| Underlying risk relevance | <assessment> |
| Confirmed production defect status | <confirmed, ruled out within scope, or unconfirmed and why> |
| Recommended reviewer action | <manual review, test, refactor or no immediate action> |

## Defects discovered and corrected

| Category and finding | Discovery and impact | Resolution | Regression evidence |
| --- | --- | --- | --- |
| <application defect, test deficiency or tooling limitation> | <phase, mechanism and impact> | <correction> | <result and link> |

<Distinguish historical corrected defects from current findings, deliberately introduced mutations and tooling limitations.>

## Acceptance gates

| Gate and scope | Required threshold or condition | Observed result | Status | Evidence |
| --- | --- | --- | --- | --- |
| <gate from approved policy or owner contract> | <threshold or condition> | <measured result> | <passed, failed, pending, blocked or not applicable> | <link> |

## Reviewer focus

- <Production file and decision or correctness property worth checking>
- <Formal assumption, security or concurrency boundary, or unresolved risk>
- <Outstanding gate or decision for human reviewers>
