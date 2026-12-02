# Verification workflow integration fixture

Use PowerShell 7.4 or newer and the governance skill's pinned powershell-yaml module. Run these checks from an isolated checkout of the skills so staged changes and installed versions are distinguishable.

```powershell
& "$governance/tests/Test-WorkflowIntegration.ps1"
& "$governance/tests/Test-PolicyMigration.ps1"
& "$skills/literate-specification/tests/Test-LiterateSpecification.ps1"
& "$skills/model-mutation-testing/tests/Test-Mutations.ps1" -Jar $pinnedTlcJar
```

The governance integration fixture exercises the supported policy and artifact contracts against a temporary project. It checks canonical feature resolution, authoritative scope classification, requirements validation, hash-pinned handovers, missing prerequisites, stale evidence, scope-bound evidence reuse, and separate feature, dependency, and release requirement acceptance. Its acceptance records are explicit fixture inputs. Reuse cases require unchanged declared bytes, phase, passed gates and tool versions. The fixture establishes validator behavior and makes no runtime application acceptance claim.

The literate and model mutation suites separately exercise formal artifact contracts and the supplied native TLC models. Keep their results separate from the governance fixture. An application release also needs its own executed tests, eligible mutation campaign, security review, and phase-specific verification evidence.

Use `-StructureOnly` when assessing artifact shape and declared hashes independently of policy. Treat its official status as unassessed. Record consumer usability separately from these structural checks. Use `-RequireReady` for official handover admission and supply the mandatory input paths for the receiving phase.
