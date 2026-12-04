# Integration

The structured contracts below are inputs and outputs for standalone specialist tools. In the simplified project workflow record findings and native evidence locations in the feature's pr-review.md.

## Dependencies and ownership

Use PowerShell 7.4+ with `powershell-yaml` 0.4.12 for governance. The extractor itself uses only PowerShell and .NET built-ins. The validator invokes the sibling `requirements-engineering` v2 validator and `verification-governance` policy, exact-byte hash, and evidence validators. Override skill roots with `-RequirementsRoot` and `-GovernanceRoot` if installed separately. Missing dependencies fail the applicable check. The project keeps approved requirements and architecture authoritative. The formal-modeler owns the specification, model manifest and model verification evidence. The primary coordinates handovers.

Run from the skill folder after materializing the project files.

```powershell
& ./scripts/Test-LiterateModel.ps1 -ProjectRoot $root -Manifest $manifest
& ./scripts/Test-LiterateModel.ps1 -ProjectRoot $root -Manifest $manifest -RequireEvidence
& ./tests/Test-LiterateSpecification.ps1
& ./tests/Test-ExampleLanguages.ps1 -Quint $quint -TlaToolsJar $jar
```

## Artifact and policy contract

The [v1 manifest schema](schemas/model-manifest.schema.json) uses project-relative paths and exact-byte lowercase SHA-256. Generated paths in the inventory are relative to `outputRoot` and ordered as in extraction. Include policy, approved v2 requirements, architecture, Markdown, checker configuration files, and additional real dependencies in the manifest `inputs` map. Include every generated artifact and the manifest itself in downstream verification evidence. The manifest references evidence by path, which avoids a hash cycle. Check a downstream handover using governance and include this manifest and any evidence referenced by the handover.

The validator requires all template sections, scope, bounds, assumptions, traceability, observables, configuration and reproducible extraction for this profile. It checks `formalModeling.supportedLanguages` and `allowNativeTla`. The preferred language is advisory. Explain a native TLA+ choice in the model rationale. Strict evidence mode requires approved policy through governance. Without evidence the model is pending. Declared reports must exist and be current even in structural mode.

Each selected requirement's property intents must all map to model properties. A deliberately smaller model can select a narrower set of requirements. Escalate an intent that cannot be checked with the selected backend before claiming this profile is ready.

The shared evidence schema does not define formal gate names. This skill binds enabled policy fields to the following IDs inside a `formal-verification` evidence record.

| Policy obligation | Gate ID |
| --- | --- |
| Type checking when supported and actual model checking | `typecheck`, `model-check` |
| Deadlock assessment | `deadlock` |
| Critical model mutation detection, isolation, survivor classification | `mutation`, `mutation-baseline`, `mutation-survivors` |
| Counterexample disposition | `counterexamples` |
| Applicable invariants and temporal properties | `invariant-<model-property-id>`, `temporal-<model-property-id>` |

Every named gate for an enabled obligation must record a passing disposition. For conditional obligations the gate report should record and explain that no work applied, such as no counterexamples, after assessing the obligation. A passing record needs limitations when the policy requires them. Governance supplies command, version, log and input checks. Retain the actual log and interpret its contents. Simulation does not fill the model-checking gate. The profile supports bounded Apalache and TLC over a finite model. Review the arguments and distinguish TLC over a model-level bound from exhaustive checking of the documented finite state space. A valid or passing record is only a structural and freshness result from this script. It does not interpret logs, prove independence or fairness, validate model semantics, or establish that a declared gate actually passed. Formal-symbol binding to the backend and classification of unsupported properties remain review obligations. Implementation and test-design gates remain with their consumers.

## Examples and fixtures

Both examples are illustrative. The automated test assembles disposable project inputs from the published sibling requirements example, the policy template, and an explicitly synthetic architecture file. Synthetic evidence is used only to exercise passing and stale evidence checks. No independent architecture schema or per-gate shared model-evidence schema is assumed. The language smoke runner extracts the actual Markdown and executes the installed or explicitly supplied tools. It has no project policy gate and does not issue project verification records.

To model-check the authentication example, extract it to a fresh directory and run the following command there with Quint 0.35.0 and Java 21. Quint's TLC backend uses Apalache for translation and can download backend tooling on first use.

```powershell
quint verify Authentication.qnt --backend=tlc --invariant=responseContract,deniedWrites
```

## Model-based test design

The current `model-based-test-design` consumer uses its `model-inventory` adapter. Build its `targets` from the reviewed manifest and approved intent. Use each mapped safety intent ID as an `invariant` target, with `requirements` containing its owner ID and `source` pointing to the model manifest. Use reviewed action IDs as `transition` targets where application observations exist. Keep temporal properties in formal evidence and derive separately reviewed bounded test obligations when appropriate. The adapter has no `temporal` target kind.

Freeze the manifest and adapter before emitting evidence. Use InputsOnly for producer preflight and RequireEvidence for the completed handover. Use the governance merger to bind the checker, mutation and disposition records to the manifest and optional inventory. Hash the manifest, original generated model and configuration, and other model inputs in the adapter. The test-design plan points its `manifest` field at that adapter. Include its hash in the formal and mutation evidence consumed by test design. The adapter must not hash an evidence file that itself hashes the adapter. If separate model-mutation evidence exists, keep it under its own phase and link it as an input of the aggregate formal report rather than adding that separate report to the manifest's formal-phase evidence list.
