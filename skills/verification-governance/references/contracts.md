# Compatibility contracts for standalone specialist tools

The [local verification workflow](../SKILL.md) records decisions in the shared Markdown review and consumes native evidence. The contracts below describe compatibility inputs and outputs used by retained specialist validators and archived workflows.
PowerShell 7.4+ and powershell-yaml 0.4.12 are prerequisites. Use exact-byte lowercase SHA-256, project-relative forward-slash paths, and no symlinks/reparse points in evidence paths. Templates are placeholders, not evidence. Policy v2 is the canonical contract; older policies require explicit migration. Approval is a user decision, not authenticated by a YAML field.

For formal verification require requirements, architecture, policy, model source and configuration; for test design require requirements, policy and applicable verified model evidence; for implementation require requirements, policy, test design, source/test inputs and applicable model evidence. Enumerate concrete files, including transitive dependencies; pass them via RequiredInputs. Do not use directory hashes. A ready handover means ready for the next phase, not implementation acceptance. For phases before policy approval use pending records. Record exclusions and applicability decisions in limitations and gate reasons. Gate IDs must be unique. Passing evidence requires approved policy, successful recorded commands, logs hashed as inputs, and passing or justified non-applicable gates. A phase-specific validator must independently establish the required gate set and interpret tool results; exit code alone is insufficient. No script here proves coverage or model correctness.

Run from any directory with explicit project root:
```powershell
pwsh -File scripts/Test-CoveragePolicy.ps1 -ProjectRoot $root -RequireApproved
pwsh -File scripts/Get-ArtifactHashes.ps1 -ProjectRoot $root -Paths coverage-policy.yaml,engineering/requirements/requirements.json
pwsh -File scripts/Test-VerificationEvidence.ps1 -ProjectRoot $root -Path $report -RequiredInputs @('engineering/requirements/requirements.json') -RequirePassed
pwsh -File scripts/Test-AgentHandover.ps1 -ProjectRoot $root -Path $handover -RequiredInputs @('engineering/requirements/requirements.json') -RequireReady
```
The examples use PowerShell array syntax when invoked from PowerShell; invoke scripts directly with `&` for array parameters. The requirements skill retains its existing validator and schema versions. Its EvidencePath accepts the shared inputs map.

## Formal verification aggregation

Freeze the manifest and planned output paths first. Producers use the literate validator's InputsOnly switch to validate extraction and upstream hashes before downstream evidence exists. Use Merge-FormalVerificationEvidence.ps1 with the project-relative manifest, a checker governance record, the mutation report when required and current disposition evidence for reviewed gates. Save the output at the manifest's planned aggregate evidence path and run the literate validator with RequireEvidence.

Checker records remain pending for overall governance. The aggregator resolves the mandatory formal gate set, checks property IDs against checker symbols, verifies exact inputs and campaign artifacts, and requires passing reviewed dispositions. For native TLC list the manifest and other upstream dependencies in the verification plan's context. Include the same dependencies in the mutation campaign. For Quint use the pinned verification and mutation runners.

[Policy enforcement matrix](policy-enforcement.md)

For the design handover pass ModelInventory to the aggregator to hash its exact deterministic output. ExportMutationPhase emits the separately typed formal-mutation handover from the same validated inputs. Keep its file separate from the formal-verification record. The inventory never hashes either downstream record.
