# Replay integration

Use PowerShell 7.4+ and the sibling verification-governance skill. Supply the raw exporter file, source model, revision, tool version, command, reviewed requirement and property IDs, and hashes for all applicable model inputs. Production bundles additionally require the application coverage policy. Keep the source configuration, log, and mutation identity in the shared provenance when applicable. Governance validates exact project-relative paths and SHA-256. The bundle records annotated action names because transitions cannot always be attributed from state values alone. Check those names and requirement/property IDs against the actual manifest and requirements during handover. This local contract can be adapted when the upstream trace and manifest producers stabilize.

Use the reference mapping and obligation schemas to author the objects embedded in the bundle. Keep schedule order and checkpoints meaningful for the implementation harness. Record the relationship between this obligation and the design plan's target IDs. Replay design can be ready after validation even when execution has yet to start. After execution, use the replay-evidence schema with matching IDs, concrete observations and actual schedule, including barrier order. Hash both the bundle and its input artifacts, plus the shared governance execution record. Validate with `scripts/Test-ReplayEvidence.ps1`. The implementation owner verifies the logged test identity, outcomes, and phase-specific gates before accepting a passed replay claim.

Fixtures in [examples](examples/) cover rejection and authorized admission, stale optimistic writes, outbox recovery, and duplicate delivery. Each bundle contains a complete structured obligation and references its synthetic raw trace. The TLC fixture exercises the documented JSON layout. Run `tests/Test-Replay.ps1` to validate all bundles and deliberate invalid inputs.

```powershell
& ./scripts/Test-Replay.ps1 -ProjectRoot ./examples -Bundle ./examples/authentication.json
$states = & ./scripts/Test-Replay.ps1 -ProjectRoot ./examples -Bundle ./examples/optimistic-concurrency.json -Normalize
```

The `tlc-text` bundle format consumes preserved native TLC or Quint TLC counterexample logs directly. `Read-TlcTextTrace.ps1` extracts ordered full states, provides formal action symbols for mapping, and preserves supported loop markers. A state can contain a bare assignment for one variable or TLC conjunction syntax for several variables. Indented continuations of composite values retain their TLA+ text with LF line breaks. The parser rejects incomplete or ambiguous state records. Use a portable exporter for other layouts. The bundle still needs reviewed application action, observation and assertion mappings.

An executable obligation may appear in both a test plan and its replay bundle. Pin the replay bundle in the plan's existing input hash map and use the same requirement IDs, invariant targets and risk. The executable adapter counts that obligation once and preserves both references. Repeated replay bundles with the same obligation ID must agree on their structured content, including provenance, assertions and schedule.
