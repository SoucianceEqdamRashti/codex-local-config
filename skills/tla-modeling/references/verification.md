# Verification backends and execution

| Backend | Appropriate evidence |
| --- | --- |
| SANY | Native TLA+ syntax, semantic and level checks. TLC can still expose evaluation errors. |
| Native TLC | Explicit-state checking over a finite reachable graph, including safety, supported temporal formulas and deadlock assessment. |
| Quint TLC | Finite explicit-state verification when the installed Quint translation and TLC support the selected actions, temporal formula and fairness. |
| Quint Apalache | Symbolic checks up to a recorded transition bound. Check support for the exact property and command from the installed version. |
| Quint run or TLC simulation | Sampled exploration and witnesses. Keep the seed and trace metadata. |

Use the [Quint CLI reference](../../quint-lang/guidelines/cli.md) and the [official backend documentation](https://quint.sh/docs/model-checkers) for the installed version. Prefer native TLA+ when translation would lose required semantics. Compare bounds, enabled actions, safety, temporal assumptions, and mutation results before adopting a migration.

## Native runner

Run in PowerShell 7.4+ with the governance YAML dependency and a trusted Java installation. Supply a reviewed SHA-256 pin for the TLC jar. The tested contract is TLC 2.19 from TLA+ tools 1.7.4. Qualify new releases against the fixtures before relying on output classification. [Upstream TLC status mapping](https://github.com/tlaplus/tlaplus/blob/v1.7.4/tlatools/org.lamport.tlatools/src/tlc2/output/EC.java)

```powershell
& ./scripts/Invoke-TlaVerification.ps1 -ProjectRoot $project -Plan 'engineering/models/run.json' `
    -Output 'engineering/verification/tlc-run-01' -Jar $tlcJar -JarSha256 $reviewedPin `
    -TimeoutSeconds 60 -HeapMiB 512
```

Use a new output directory. The runner stages declared dependencies by basename, runs Java, SANY and TLC with one worker and a fixed fingerprint polynomial, preserves raw logs and writes a result and governance evidence. Heap and per-command time are bounded. Host disk use and JVM off-heap memory require external limits when those resources matter. The tool does not dispatch distributed TLC.

Use a singular INVARIANT or PROPERTY directive with one operator per line. Keep each check explicit. Use a separate config for each temporal formula when a counterexample must identify that formula and the backend reports only a combined violation. Set SPECIFICATION to the formula that includes the intended fairness. Review state constraints for any removed successors. Enable deadlock checking by default. If a valid terminal state or explicit idle behavior makes it uninformative, document that observation. Disabling TLC deadlock checking requires an explanation when the policy calls for assessment. A separate safety or temporal goal can establish the intended form of progress.

Inspect the [result](../schemas/verification-result.schema.json), command logs, distinct-state count and queue size. Automation should read the outcome from the result. The PowerShell process exit code indicates script execution. TLC runs in breadth-first model-checking mode. A completed positive run applies to the staged configuration and documented bounds. Timeout, evaluation errors, unsupported formulas, a pin mismatch, or missing tooling leave verification unresolved. A violation points to its raw TLC log, including a finite prefix or lasso when supplied. This adapter does not generate native ITF. Keep raw TLC logs and give replay tooling a separately reviewed conversion if needed.
