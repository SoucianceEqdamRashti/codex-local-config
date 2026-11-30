# Test design integration

Use PowerShell 7.4+ and powershell-yaml 0.4.12. Copy and approve the canonical governance policy at the application project root. The local policy template remains a compatibility copy. The harness resolves project-relative paths and checks exact SHA-256 using governance helpers. Design reports are versioned phase supplements. Wrap them in a shared verification evidence record and agent handover with input and output hashes, commands, logs, versions, assumptions and exclusions. Validate both with the governance scripts before claiming phase readiness.

The plan embeds typed obligation records. Individual templates and schemas support authoring those records. Map obligations to independently inventoried IDs. Requirements and acceptance denominators come from the EARS v2 document. Safety property intents must appear as invariant targets. For model-derived targets, use the local model-inventory adapter until upstream manifest, mutation and concurrency contracts stabilize. The input dependencies must include the original models, configuration, sourced target lists and selected traces. Include actual governance-shaped formal verification and mutation evidence. Their phase owners validate gate semantics. Ensure every applicable model candidate and its property or documented disposition appear in the reviewed handover; automation cannot infer completeness from the inventory. Where a counterexample represents a real open model failure, capture the failing evidence and route the blocker to the primary before a passing design handover. Draft its application obligations from the approved expectation while the model failure remains open.

Consume the review and evidence from [native TLC verification](../tla-modeling/INTEGRATION.md), [model mutation](../model-mutation-testing/INTEGRATION.md) and [concurrency design](../concurrency-testing/INTEGRATION.md) where applicable. Keep the report and supplied governance evidence distinct. Review each inventory against the actual upstream output before approval.

The coverage tool reports explicit numerators, denominators, missing IDs or tuples and documented exclusions. It applies the highest relative risk to each domain and adds a full-assignment gate for small domains selected for exhaustive testing. An unapproved policy or an illustrative input keeps the gate pending. Nonpassing model evidence remains visible and blocks design sign-off. Exhausting the improvement budget with gaps produces blocked status. Invalid or stale input terminates validation. Record that failure in the shared governance evidence. Reviewers confirm feasibility, oracle independence, scope, exclusion approval and the connection between mutation detectors and executable behavior.

```powershell
$report = & ./scripts/Measure-TestDesign.ps1 -ProjectRoot $root -Plan $plan
ConvertTo-Json -InputObject $report -Depth 100
& ./scripts/Measure-TestDesign.ps1 -ProjectRoot $root -Plan $plan -SuggestRows
```

Run `tests/Test-Combinations.ps1` for the six-row constrained oracle and `tests/Test-Design.ps1` for the authentication plan. The latter builds an isolated fixture project from the shared policy and EARS example and refreshes the hashes. Its optional `-ReportPath` writes the measured example. The example carries illustrative provenance and can never establish project compliance.
