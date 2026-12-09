---
name: verification-governance
description: Freeze and check native local verification evidence against the approved project policy and reviewed feature obligations.
---

# Verification governance

Resolve the Git project root and approved coverage-policy.yaml. Use the feature's requirements.md for obligations and the PR for findings and the decision. Supply the frozen execution plan as pr-review.md in the disposable verification copy. Review applicability, risk, exact required cases and critical evidence before collecting outcomes. Named critical behavior, formal obligations and local, owner and system acceptance remain distinct.

Use the existing public tools:

- **Run** — tools/verify_run.py FROZEN_ROOT OUTPUT [GATE ...] --seconds SECONDS. Stage a disposable source copy with the feature requirements.md and pr-review.md at its root. Keep output outside the frozen copy under a short ignored TestResults/v path. The frozen review contains the five-column verification plan. Run invokes the declared stock commands and seals the native output.
- **Check** — tools/verify_check.py FROZEN_ROOT OUTPUT [GATE ...]. Check revisits the exact inputs, sealed native output, threshold, scope and declared cases. Keep the opaque receipts with the native output. Use the supported exact tool paths bound by the commands.

Review the assigned risk threshold against the root policy before freezing the plan. Check interprets native TRX, Stryker JSON and supported TLC cases. Review other applicable formal temporal outcomes, design, trace replay, security and external obligations using the existing native tools and specialist review. Keep approved formal source, required checker configuration and standalone advanced tooling where applicable. A missing run or review stays pending or blocked under the policy.

Share one incident clock across agents and retries. Run supports --begin-incident and --incident for the ten-minute or two-attempt boundary. Third-party implementation investigations require explicit approval.
