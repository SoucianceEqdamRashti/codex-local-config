# Model-based .NET implementation verification

Use [obligation and evidence guidance](references/implementation-verification.md) with the existing code-testing workflow. See [property testing](references/property-testing.md) and [implementation mutation](references/implementation-mutation.md) for specialized gates. The dedicated [concurrency skill](../../../concurrency-testing/SKILL.md) owns controlled interleavings. Use model-trace-replay for trace selection and action/state mapping when installed.

The checked-in JSON is a self-contained local fixture. When the upstream skills are installed, validate against their published schemas. For the version 1 test plan, read each `obligations[].record` and preserve `id`, `requirements` and invariant targets resolved against `targets`. Join the replay bundle obligations by their own IDs and trace IDs. Apply approved applicability dispositions, routing mutation obligations to mutation evidence and retaining every applicable required obligation. The adapter schema covers mappings to VSTest Fact identities. Reconcile the entire applicable denominator before measuring results.

From this directory on a compatible SDK, run the exercise in a fresh results directory:

```powershell
dotnet test examples/ObligationExamples/ObligationExamples.csproj --results-directory TestResults/example --logger "trx;LogFileName=obligations.trx" --collect "XPlat Code Coverage"
$runExit = $LASTEXITCODE
./scripts/Measure-ObligationRun.ps1 -Mapping templates/obligations.fixture.json -Trx TestResults/example/obligations.trx -ExitCode $runExit
./tests/Test-ObligationRun.ps1
```

Check the exact TRX identities for your runner. For theories, parameterized methods, multi-targeted runs, or MTP reports whose identities differ, expand the mapping and use an adapter that can enforce the full required case set. The example uses one Fact per obligation and one report for the entire scope. Preserve the log, TRX, coverage file and mapping. The measurement script emits fixture or project-local execution counts and hashes; use governance validation for passing evidence and policy compliance.

For a project run set `fixture` to false and pass `-RequiredIds` from the approved, independently derived execution inventory. Build the inventory from the validated design and replay artifacts, excluding only documented inapplicable obligations and handling implementation mutation obligations through their separate evidence gate. A missing required test still needs a mapped identity and stays pending until execution.

Use Test-ObligationMapping.ps1 with project-relative plan, mapping and applicable replay bundle paths. It validates the design inputs and exact requirement/invariant IDs against the mapped tests. Pass its RequiredIds to Measure-ObligationRun.ps1 and retain its Inputs with the run evidence. Supply reviewed class and method names from the executable tests.
