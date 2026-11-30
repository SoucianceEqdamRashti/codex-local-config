# Mutation selection and disposition

| Defect | Typical semantic edit | Target evidence |
| --- | --- | --- |
| Weakened guard or incorrect authorization | Accept another principal, key class or tenant | Unauthorized protected effect |
| Missing validation | Allow an invalid, stale or absent value | Observable rejection or unchanged protected state |
| Incorrect transition | Assign the wrong status or transition from an illegal predecessor | Legal-state or transition property |
| Unauthorized side effect | Permit a durable write on rejection | No protected writes or messages |
| Incorrect action order | Acknowledge before the durable effect | Accepted requests cannot disappear |
| Broken atomicity | Commit one participant before the other, exposing a crash point | Independent agreement between durable states |
| Lost update | Remove the version comparison | Number of accepted logical writes agrees with the resulting value |
| Duplicate effect | Skip a deduplication record check | At most one effect per retained identity |
| Incorrect retry | Reuse a stale value, consume the budget incorrectly, or retry a permanent failure | Correct retry boundary and no excess effects |
| Missing recovery | Remove the action that resumes a durable item | Pending state leads to repair or allowed terminal outcome |
| Incorrect acknowledgement | Lose the acknowledgement or mark the wrong event received | Delivery and processing bookkeeping agree |
| Nontermination | Add a reachable cycle or block the only progress-making transition | A fair counterexample lasso |

Prioritize defects that can be represented in the chosen bounds. Where a feared behavior requires two concurrent actors, two deliveries, or a crash window, use a small domain that includes those possibilities. Each edit should express one defect and leave the checker configuration and intended properties intact. Inspect the diff, including helpers shared by transitions and properties.

Classify a completed run with an attributable behavioral counterexample as detected. A completed positive run is surviving unless an independent review establishes equivalence and records the relevant evidence. Equality within one bounded run is insufficient to establish equivalence. Treat parse/model configuration failures as invalid, budget expiry as timeout, and launcher or evaluator failures as tool errors. Report an actual violation with uncertain or unexpected attribution as unresolved. Record unexecuted items separately, including reviewed exclusions and a stopped baseline. Retain all these outcomes in the report.

Review assumptions, reachability, independent properties and domain bounds for surviving mutations. For example, the authorization fixture's at-most-authorized-effects invariant allows denial of every request. If valid-key service is required, derive a success property from that requirement. Preserve prior reports and rerun the corrected baseline and affected mutants. Follow the project policy's improvement-iteration budget across runs.

Apply reviewed equivalent or invalid exclusions only with justification and a reviewer reference. The runner never counts invalid input as detection and leaves applicable failures visible. Stryker.NET checks implementation code and executable tests under its own denominator and gates. A model detection is evidence about property strength within the formal domain.
