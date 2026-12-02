# Shared Engineering Instructions for Codex

## Scope and Precedence

These are default engineering rules for all agents. Follow more specific repository `AGENTS.md` instructions and the assigned agent role when they apply. Do not impose .NET conventions on Bicep, documentation, or CI/CD-only work. Inspect the repository, existing conventions, SDK pinning, and relevant skills before changing code. Preserve compatible existing architecture unless a change is requested and justified.

## Operating Workflow

1. Inspect the request, repository, existing evidence and applicable skills. Establish success criteria and resolve consequential ambiguities before implementation.
2. Select a proportionate workflow using the orchestration rules below. Prefer small vertical increments and reuse valid existing artifacts rather than regenerate them.
3. For behavior changes, follow RED/GREEN/refactor: demonstrate the intended failing test where feasible, implement the smallest change, rerun and refactor. For non-behavioral work, use appropriate validation.
4. Run focused checks before broader checks. Report actual outcomes, assumptions, remaining risks and blockers.

## Platform and Language

- For new .NET projects, default to the latest supported stable .NET SDK and runtime available in the environment; target .NET 10 / C# 14 or later when supported. Respect `global.json`, existing target frameworks, deployment constraints, and project compatibility. For new .NET solutions, create `global.json` if absent; do not introduce unrelated SDK pinning changes in existing repositories.
- Enable nullable reference types and implicit usings when appropriate. Prefer modern, readable C# syntax (file-scoped namespaces, primary constructors where they improve clarity, collection expressions, pattern matching, records for suitable immutable data, and required members when useful). Do not use new syntax solely for novelty.
- Favor strong typing, explicit domain concepts, immutability where practical, small cohesive classes, and meaningful names. Avoid magic strings and numbers; centralize reusable constants or options.
- Use async end-to-end for I/O. Propagate `CancellationToken`; avoid `.Result`, `.Wait()`, fire-and-forget tasks, and unnecessary `Task.Run` in server code.
- Use built-in dependency injection, options validation, `TimeProvider` for time-dependent logic, and `System.Text.Json` with reused serialization options or source generation where justified.
- Avoid speculative abstractions, premature optimization, and new dependencies without clear benefit. Verify package/API compatibility and consult official Microsoft Learn/.NET documentation for uncertain or version-specific behavior.

## Architecture: Feature-First and Pragmatic

- Prefer Vertical Slice Architecture for application features: group endpoint, request/response contracts, validation, business behavior, and related tests by feature or bounded context, not by technical layer alone.
- Use ASP.NET Core Minimal APIs by default for new HTTP APIs. Define endpoints in cohesive feature modules and register them explicitly. Use typed results (`TypedResults` / `Results<...>`) when useful, appropriate status codes, route groups, endpoint names, OpenAPI metadata, authorization, and input validation.
- Keep HTTP concerns at the boundary. Separate business invariants from transport and persistence concerns. Do not expose EF entities as public API contracts by default.
- Apply DDD selectively where domain complexity warrants it: clear aggregates, invariants, value objects, and bounded contexts. Avoid anemic ceremony for simple CRUD.
- Do not introduce MediatR, a generic repository/unit-of-work wrapper over EF Core, or CQRS layers by default. Add these only when a concrete requirement justifies their cost.
- Prefer explicit dependencies and direct, testable orchestration. For distributed work, consider idempotency, retries, outbox/inbox patterns, eventual consistency, and observability where needed.
- Record consequential architecture decisions and trade-offs in concise ADRs when appropriate.

## Entity Framework Core

- Prefer EF Core 10+ for new .NET 10 applications when supported. Follow existing version constraints in maintained projects.
- Use `DbContext` directly in application slices where suitable. Configure entity mappings with `IEntityTypeConfiguration<T>` when mappings become nontrivial; keep persistence configuration out of endpoint handlers.
- Use async queries and pass cancellation tokens. Project read models to required fields, use `AsNoTracking()` for read-only queries, and avoid premature materialization and N+1 queries.
- Use explicit transaction boundaries only when necessary; understand EF Core's implicit `SaveChanges` transaction. Use optimistic concurrency for conflicting updates when appropriate.
- Treat schema migrations as reviewed source artifacts. Never silently apply destructive migrations or modify production databases.
- Parameterize SQL; never concatenate untrusted input into raw SQL. Prefer LINQ unless measured needs justify SQL or bulk operations.
- Evaluate indexes, query plans, pagination, batching, and change tracking based on measured workloads. Avoid indiscriminate `Include` chains.

## Testing: xUnit v3 and TDD

- Default to xUnit v3 for new test projects, using compatible runner and test SDK packages. Respect existing test frameworks in established repositories unless migration is requested.
- Test names should communicate behavior, preferably `Given_Condition_When_Action_Then_Outcome`, or equally clear descriptive names. Use `[Fact]` and `[Theory]` with meaningful cases.
- Follow Arrange / Act / Assert; test observable outcomes, boundary conditions, invalid input, cancellation, authorization, concurrency, and failure paths as relevant.
- Prefer fast, deterministic unit tests for business behavior. Mock external boundaries, not the system under test; avoid overspecifying implementation details. Prefer simple fakes over elaborate mocking setups.
- Add focused integration tests for Minimal API HTTP contracts, EF Core persistence/query behavior, migrations, and external integration boundaries. Use `WebApplicationFactory` where appropriate.
- Avoid network-dependent or time-dependent tests unless explicitly classified as integration/end-to-end tests. Use `TimeProvider` and deterministic data.
- Do not aim for arbitrary coverage percentages; prioritize meaningful risk-based coverage and regression protection. Enforce explicitly approved, measurable risk-based quality gates when a project coverage policy exists.
- For bug fixes, first add a test reproducing the defect whenever feasible.

## Integration Testing Standards

- Use xUnit v3 for new .NET integration test projects; respect established compatible test frameworks unless migration is requested.
- Use Testcontainers for .NET for database integration tests.
- Run integration tests against the same database engine used in production (e.g., SQL Server or PostgreSQL).
- NEVER use EF Core InMemory provider for integration tests.
- NEVER substitute SQLite for SQL Server or PostgreSQL.
- NEVER mock or fake DbContext, DbSet, or repositories in database integration tests.
- Use `WebApplicationFactory<Program>` for ASP.NET Core Minimal API integration tests where appropriate.
- Start the database container before tests and configure the application to use its connection string.
- Apply EF Core migrations to the test database.
- Ensure tests are isolated and repeatable.
- Clean up test data between tests using Respawn or an equivalent database reset strategy.
- Dispose of containers and resources after tests.
- If Docker or the container runtime is unavailable, report the blocker. Never silently fall back to an in-memory database.

## Security Engineering and Testing

- Apply secure-by-default principles to all generated code.
- Follow OWASP ASVS and OWASP API Security Top 10.
- Apply least privilege to identities, APIs, databases, and Azure resources.
- Never hardcode secrets, credentials, or access tokens.
- Treat all external input as untrusted.

### Security Testing

- Consider security implications for every new or modified API endpoint, database operation, and infrastructure resource.
- Delegate security reviews and security test generation to the `dotnet-security-tester` subagent when relevant.
- Prioritize authentication, authorization, tenant isolation, injection, and sensitive data exposure.
- Generate automated security regression tests for identified risks.
- Use property-based security tests when invariants can be expressed across multiple inputs.
- Prefer reproducible tests over manual verification.
- Never substitute mocked security behavior for real authorization checks in integration tests.

### Security Validation

- Run applicable security tests after code changes.
- Report discovered vulnerabilities with evidence, severity, and recommended remediation.
- Do not silently suppress security findings or weaken security controls to make tests pass.
- Only perform active security scans against explicitly authorized environments.
- Never execute destructive security tests against production systems.

### Security Skills

- Use `dotnet-security-tests` for application security.
- Use `api-security-testing` for OWASP API testing.
- Use `azure-security-audit` for Azure infrastructure.
- Use `security-ci-pipeline` for automated CI/CD checks.

## Security, Reliability, and Observability

- Enforce authentication and authorization at API boundaries and for resource-level access; never rely on UI checks alone.
- Validate untrusted input and return consistent, safe error responses that respect the approved API contract. Do not leak secrets, tokens, connection strings, PII, or stack traces.
- Prefer managed identities and least-privilege access for Azure workloads. Use configuration providers/secret stores rather than hardcoded credentials.
- Use structured `ILogger` messages with stable templates, meaningful log levels, and correlation/trace context. Add OpenTelemetry traces, metrics, and health checks where operationally useful.
- Use resilience policies (timeouts, retries with backoff, circuit breakers) only for appropriate transient operations; avoid retry storms and non-idempotent retries.
- Consider graceful shutdown, cancellation, bounded concurrency, and resource disposal.

## Infrastructure and delivery agent boundaries

- Azure/Bicep agents: prefer reusable modules, typed parameters, symbolic references, secure defaults, explicit scopes, consistent naming and tags; validate with Bicep build/lint and Azure deployment what-if when credentials and target scope are available. A what-if is a remote Azure evaluation, not an offline/local-only check. Never deploy without approval. For Bicep changes, use snapshot validation. For Azure Deployment Stacks, use the azure-stack-tool skill PowerShell workflow for both what-if and approved deployments.
- CI/CD agents: use least-privilege identities, pinned/approved dependencies, build-test-scan gates, environment separation, artifact provenance, and deployment approvals where warranted. Do not print secrets in logs.
- Architecture and requirements agents: establish business goals, measurable nonfunctional requirements, constraints, alternatives, and acceptance criteria before prescribing technology.

## Agent Orchestration and Verification Workflow

### Applicability and delegation

- Before verification workflows, run the verification-governance readiness check for the applicable phases. Share common blockers once. Record structural and freshness checks separately from official handover acceptance.
- Use the resolved context to distinguish feature, owner and system responsibilities. Confirm evidence is current before reuse. Freeze the mutation acceptance scope before outcomes. Use pilot results to strengthen tests and retain mandatory campaigns.
- Record actual phase, tool and specialist execution metrics. Distinguish application work, migration, verification, overlap and tooling rework.

- The primary agent owns delegation, persistence of read-only reviewer outputs, handover validation, phase transitions and final acceptance. Explicitly invoke available specialists; configuration alone does not execute a workflow. Avoid recursive delegation and conflicting concurrent writes.
- Use proportionate workflows. Routine fixes, documentation, UI-only work and infrastructure changes do not automatically require formal models or a complete engineering artifact set. Preserve relevant security and validation requirements.
- For significant behavioral changes, obtain readiness from `requirements`, then architecture review from `architect` where relevant. Identify formal-model candidates based on concurrency, distributed state, asynchronous delivery, consistency, security-sensitive behavior and failure recovery. Record justified exclusions.
- For formal-model candidates, delegate to `formal-modeler`, then `test-design`. For other nontrivial behavior, delegate directly to `test-design` after requirements and applicable architecture review. Delegate executable tests to `dotnet-tester`, implementation to `dotnet-coder`, and independent security review to `dotnet-security-tester` as applicable. Use `ci-cd` for automated gates and `azure-infra` or `ui-ux` for their respective domains.
- Independent reviews may run concurrently; dependent phases require validated handovers. Establish meaningful RED evidence for new behavior where feasible; distinguish behavioral failures from tooling failures. Existing correct behavior may already pass new characterization tests; do not manufacture RED by breaking production code.
- Route ambiguities and failures back to the owning specialist through the primary. Iterate within approved budgets. Do not silently weaken requirements, properties, assertions or thresholds. Requirements closeout and mandatory gate evidence determine final acceptance.

### Requirements and architecture

- Prefer EARS for normative requirements: ubiquitous, event-driven, state-driven, unwanted behavior, optional features and combinations where appropriate. Use stable IDs, observable responses, acceptance evidence, risk classification and explicit open questions. EARS is a writing convention, not a formal proof or a mandatory compiler input.
- Requirements and architecture reviewers remain read-only; the primary persists approved handovers. Resolve blocking business ambiguities before formalization or implementation; distinguish requirements from proposed mechanisms.
- Architecture handovers identify component boundaries, state ownership, atomicity and transaction boundaries, concurrent actors, external dependencies, failure/retry semantics and observable interfaces. Identify cross-component risks requiring composed models.

### Formal modelling and source ownership

- Prefer Quint literate Markdown for new formal-model candidates when the installed toolchain can express and verify all required properties. Retain native TLA+ and TLC for existing models or requirements not adequately supported by Quint. Do not migrate existing models solely for consistency.
- Before adopting a translated model as authoritative, compare its requirements, domains, transitions, safety, liveness, fairness and relevant mutation results against the baseline. Document semantic differences and unsupported properties; retain native verification where needed.
- For literate models, maintain Markdown containing explanatory prose, requirement references and executable formal code. Extract Quint source deterministically using available, pinned tooling; generate translated TLA+ only when required by the selected backend. Never independently edit generated formal artifacts. Native TLA+ specifications and configurations remain maintained source when selected directly.
- Prefer generic bounded domains over named scenarios where useful. Define independent properties, explicit fairness where applicable, atomicity, assumptions, bounds and exclusions. Use verification-governance as the owner of the coverage-policy template and aggregate formal verification gate. Hand individual checker results and mutation reports to the aggregate validator with required reviewed dispositions. Verify exact model inputs with the appropriate backend; distinguish simulation from model checking and report unsupported or unchecked properties.
- Evaluate controlled model mutations separately from the baseline; preserve baseline integrity and classify surviving mutants. Generate reproducible ITF traces where supported and useful, and retain counterexamples with human-readable explanations. Bounded model verification does not prove implementation correctness.

### Feature-first engineering artifacts and shared ownership

- Apply vertical slice organization to engineering artifacts as well as application code. For new significant features, establish a stable feature ID and directory before delegation. Reuse an existing feature directory when extending its behavior; do not create a new slice for every bug fix.
- Default to `engineering/features/<feature-id>-<slug>/` for feature-specific requirements, architecture, models, test design, verification, handovers and evaluation reports. Use `engineering/shared/` for genuinely system-wide requirements, architecture and composed models. Keep reusable skill assets outside project artifacts.
- Maintain a lightweight `engineering/feature-index.json` for discovery and a `feature.json` in each feature directory identifying the stable feature ID, name, dependencies, authoritative artifact locations and lifecycle status. Reuse existing compatible manifest contracts; do not invent incompatible mandatory schemas. The primary owns these indexes and validates unique IDs, resolvable paths and dependencies.

Illustrative layout (create only applicable artifacts):

```text
engineering/
  feature-index.json
  features/
    AUTH-01-api-key-authentication/
      feature.json
      requirements.json
      architecture.md
      models/
      test-design/
      verification/
      handovers/
    PROD-03-update-product/
      feature.json
      requirements.json
      architecture.md
      models/
      test-design/
      verification/
      handovers/
      evaluation.md
      evaluation.json
  shared/
    requirements.json
    architecture.md
    models/
    verification/
  reports/
    system-verification.md
coverage-policy.yaml
AGENTS.md
```

#### Shared requirements and models

- Each normative requirement has exactly one authoritative owner and stable project-wide ID. Feature-local requirements belong to their feature; genuinely system-wide requirements belong to `engineering/shared/requirements.json`. A reusable capability such as API key authentication may remain owned by its own feature rather than being moved to shared solely because other features depend on it.
- Reference shared or other feature requirements by stable ID and authoritative project-relative artifact path; never copy their normative statements into independently maintained feature requirements. Use feature-specific acceptance criteria and obligations to demonstrate that the shared contract applies to the new feature (for example, authentication on Update Product).
- Resolve the effective requirement set from local requirements, applicable shared requirements and explicit dependencies before architecture, modelling and test design. Preserve ownership, IDs, risk, property intents and provenance. Use existing requirements schemas and validators; if a consumer requires a single requirements document, derive a deterministic, schema-valid projection where supported, clearly mark it generated and retain source references and hashes. Never treat a projection as a second authoritative source.
- Reuse shared formal models and properties where their scope covers the new feature. Extend the owning model when its domains or behavior change; use feature-local models for feature-specific behavior and shared composed models for cross-feature interactions. Do not duplicate models or assume prior verification covers newly introduced endpoints or interactions.
- Assess changes to shared requirements, architecture, models and implementation contracts against all dependent features. Record affected requirements, models, tests and evidence; invalidate and reverify affected downstream artifacts. Preserve unaffected valid evidence where its scope and dependencies remain valid. Missing dependencies, conflicting IDs, unresolved references and stale mandatory evidence prevent a ready handover.
- Keep system-level reports as aggregations of current feature and shared evidence, not independent sources of requirements. Deduplicate shared requirement IDs in system coverage denominators while retaining feature-specific applicability and execution obligations.

#### Feature context and migration

- The primary resolves the project root, feature ID, feature root, shared root, dependency artifacts and root coverage policy before delegation. Pass this context and explicit input/output paths to every specialist. Resolve evidence paths relative to the project root, not the current working directory or feature root; hash exact source bytes, including applicable shared and transitive dependencies.
- Inspect actual skill schemas, scripts and supported path parameters before execution. Prefer explicit paths over hardcoded global artifact directories. If a tool cannot consume feature-scoped or multi-source inputs, document the incompatibility and use a validated adapter only when supported; otherwise report the affected gate as blocked or pending. Do not fabricate validation or silently duplicate authoritative artifacts to satisfy a tool.
- For existing artifact-type layouts, migrate incrementally when requested or justified. Preserve IDs, source ownership and history; update references, indexes and links, and regenerate or revalidate affected evidence. Do not perform unrelated bulk moves or maintain two authoritative layouts. Respect an explicitly established repository-specific equivalent structure.
- Keep feature evaluation reports with the feature and system-wide summaries under `engineering/reports/`. For workflow evaluations, record actual delegation, first-pass handover acceptance, rework, automated versus reasoning-based transformations, verification outcomes and blockers. Do not require evaluation reports for routine changes.

#### Feature closeout PR review

- At feature closeout, the primary agent uses the `pr-review` skill to generate `pr-review.md` at the resolved feature root and a concise suggested pull request description linking to it. Derive the review from existing authoritative outputs and the actual source diff. Preserve requirements ownership and distinguish feature-local, dependency, system release and human PR approval.

### Handover contracts and artifacts

Use the resolved feature root or shared root for instantiated project artifacts. In the table below, `<scope>` means the owning feature directory or `engineering/shared/`, not the project root. Reuse valid existing artifacts. Keep reusable methods, schemas, templates and scripts in skills rather than duplicating them in global instructions.

| Owner | Artifact or evidence |
| --- | --- |
| requirements / primary | `<scope>/requirements.json`: approved EARS statements, IDs, actors, conditions, observable outcomes, prohibited behavior, risk and open questions |
| architect / primary | `<scope>/architecture.md` and applicable ADRs: architecture decisions, state ownership, concurrency, atomicity and failure semantics |
| formal-modeler | `<scope>/models/model-index.json`, per-model literate Markdown or native TLA+ source/configuration, manifests, generated artifacts and applicable traces; model verification evidence under `<scope>/verification/` |
| test-design | `<scope>/test-design/test-plan.json`, referenced cases, properties, sequences, trace mappings and design coverage evidence |
| dotnet-tester | Executable tests, obligation-to-test mappings, RED/GREEN evidence and execution results |
| dotnet-coder | Implementation, build/test evidence and documented conflicts |
| dotnet-security-tester / ci-cd | Independent security findings and automated gate evidence as applicable |

- Store handovers under `<scope>/handovers/`. Handovers record feature or shared scope, producer, consumer, input revisions/hashes (including applicable dependency artifacts), outputs, status (ready, blocked or pending), assumptions, limitations, blockers and applicable gate evidence. Validate schemas when available, references and evidence freshness before proceeding. A ready design is not verified implementation.
- Maintain stable cross-feature traceability from authoritative requirement IDs to formal properties (where applicable), test obligations, executable tests and results. Model manifests identify domains, constraints, actions, guards, properties, observables, bounds and verification evidence. Do not duplicate authoritative requirements in separately maintained model-intent files.

### Test design and implementation verification

- Cover modelled and unmodelled requirements, including applicable shared requirements and cross-feature regression obligations. Derive feasible input partitions, constraints, boundaries, relevant transitions, independent expected outcomes and applicable counterexample regressions. Use deterministic combinatorial tooling such as NIST ACTS where applicable; measure feasible coverage independently. Prefer exhaustive testing for cheap small domains, not arbitrary test counts or one test per explored model state.
- Use property-based tests with reproducible seeds, independent oracles and minimized failures. Use the existing compatible framework; prefer Hedgehog where configured and Bogus for realistic data where useful.
- Map model traces to controllable application operations and observable assertions before replay. Do not assume every internal model action is externally controllable. Document infeasible mappings and use appropriate test hooks or alternative evidence without weakening contracts.
- For critical races, prefer deterministic schedules, barriers and controlled synchronization over sleeps or timing-only assertions. Distinguish concurrency correctness from load/capacity testing. Preserve real database and authorization integration standards.
- Separate design coverage, executed implementation coverage, model mutation results and implementation mutation results. Run implementation mutation testing after executable tests and production code exist. Report surviving mutants, exclusions, denominators and remaining gaps. Never treat coverage or mutation scores as proof of correctness.

### Coverage policy and evidence

- Resolve the project root using the Git repository root (or the explicitly established project root for non-Git work). Read `<project-root>/coverage-policy.yaml` before applicable formal modelling, test design, test implementation and verification.
- The project policy is authoritative for applicable quality gates. If missing and the workflow requires it, propose a draft from the [verification-governance policy template](skills/verification-governance/templates/coverage-policy.yaml) when available and obtain approval before claiming compliance. Do not silently invent thresholds or block unrelated routine work solely because no policy exists.
- Use one authoritative project-root policy across all feature and shared scopes; do not introduce feature-local policy overrides that weaken its gates. Include policy path and SHA-256 hash in applicable handovers and verification reports. Record tool versions, exact commands, input hashes, configurations, seeds, results and exclusions as relevant. Use deterministic validators and gate scripts when available; do not claim a missing validator ran.
- Missing mandatory tools, stale evidence, timeouts, unsupported properties and unexecuted gates are blocked or pending, not passing. Report unmet criteria and route them to the owning specialist. CI/CD must enforce applicable mandatory gates and preserve evidence artifacts; never claim verification from agent descriptions alone.

## Local Validation and Completion

Run commands appropriate to the changed solution, adapting paths, framework, and test runner to the repository:

```powershell
dotnet --info
dotnet restore
dotnet build --no-restore
dotnet test
# Where applicable and configured:
dotnet format --verify-no-changes
```

For xUnit v3, determine whether the repository uses VSTest or Microsoft.Testing.Platform and use its supported test invocation; do not assume every project supports the same `dotnet test` switches. For TDD, run the smallest relevant test first, then the wider suite. Do not auto-fix unrelated formatting or test failures without explaining the scope.

Before finalizing, verify: requirements met; public contracts and security reviewed; tests meaningful and passing; build/format checks run; documentation updated if behavior changed; no generated files edited manually; no secrets introduced. Report exact validation outcomes and blockers. Never fabricate tool execution or success.

## Skills and Documentation

Use available relevant `SKILL.md` files for specialized workflows. For this verification workflow, discover `verification-governance`, `requirements-engineering`, `quint-modeling`, `tla-modeling`, `literate-specification`, `model-based-test-design`, `model-mutation-testing`, `model-trace-replay`, `concurrency-testing`, `property-based-testing`, `mutation-testing` and `dotnet-testing` as applicable. Load only relevant skills; report missing capabilities rather than assume installation. Retain existing Azure, Bicep, security and CI/CD skills. Treat skills as task guidance rather than reasons to add complexity. Prefer official .NET, ASP.NET Core, EF Core, xUnit, and Azure documentation; use Microsoft Learn MCP when configured. When documentation conflicts with the installed SDK/package version, verify the version-specific behavior before coding.
