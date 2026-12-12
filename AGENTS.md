# Shared Engineering Instructions for Codex

## Scope and Precedence

These are default engineering rules for all agents. Follow more specific repository `AGENTS.md` instructions and the assigned agent role when they apply. Do not impose .NET conventions on Bicep, documentation, or CI/CD-only work. Inspect the repository, existing conventions, SDK pinning, and relevant skills before changing code. Preserve compatible existing architecture unless a change is requested and justified.

## Operating Workflow

1. Inspect the request, repository, existing evidence and applicable skills. Establish success criteria and resolve consequential ambiguities before implementation.
2. Select a proportionate workflow using the orchestration rules below. Prefer small vertical increments and reuse valid existing artifacts rather than regenerate them.
3. For behavior changes, follow RED/GREEN/refactor: demonstrate the intended failing test where feasible, implement the smallest change, rerun and refactor. For non-behavioral work, use appropriate validation.
4. Run focused checks before broader checks. Report actual outcomes, assumptions, remaining risks and blockers.
5. Once requirements are ready, carry the change through implementation, independent review, required checks and a verified draft PR. Escalate unresolved business choices, breaking contracts, material risks and actions that require explicit authorization. Use the repository runbook for environments and release authorization.
6. For work that spans several milestones, record scope, completed and pending verification, blockers and the next action in the active PR. Before a PR exists, keep a short checkpoint in an ignored working directory. When resuming, verify the remote PR head and base, worktree state, and latest workflow runs before acting or reusing evidence. Preserve existing edits and resume the next incomplete step.

## API request examples

When a feature adds an HTTP API endpoint or changes one in a way that affects its request example, update the project's `.http` request file in the same pull request. Include an example for each new endpoint and keep methods, routes, headers, request bodies, authentication setup, and request order accurate.

## Platform and Language

- For new .NET projects, default to the latest supported stable .NET SDK and runtime available in the environment; target .NET 10 / C# 14 or later when supported. Respect `global.json`, existing target frameworks, deployment constraints, and project compatibility. For new .NET solutions, create `global.json` if absent; do not introduce unrelated SDK pinning changes in existing repositories.
- Enable nullable reference types and implicit usings when appropriate. Prefer modern, readable C# syntax (file-scoped namespaces, primary constructors where they improve clarity, collection expressions, pattern matching, records for suitable immutable data, and required members when useful). Do not use new syntax solely for novelty.
- Favor strong typing, explicit domain concepts, immutability where practical, small cohesive classes, and meaningful names. Avoid magic strings and numbers; centralize reusable constants or options.
- Use async end-to-end for I/O. Propagate `CancellationToken`; avoid `.Result`, `.Wait()`, fire-and-forget tasks, and unnecessary `Task.Run` in server code.
- Use built-in dependency injection, options validation, and `System.Text.Json` with reused serialization options or source generation where justified.
- Use injectable `TimeProvider` for application and business behavior that depends on time. Register `TimeProvider.System` at the composition root and use standard clock and timer APIs. Document exceptions for database-owned clocks, infrastructure timing and independent watchdogs.
- Avoid speculative abstractions, premature optimization, and new dependencies without clear benefit. Verify package/API compatibility and consult official Microsoft Learn/.NET documentation for uncertain or version-specific behavior.

## Local Docker on Windows

Docker on this workstation runs in WSL 2 Ubuntu. From PowerShell, use `wsl.exe --distribution Ubuntu -- docker version` to start the distribution and check its engine. Run Docker commands inside WSL and use Linux paths for bind mounts. Resolve the current checkout's path inside WSL so the same instructions work across repositories. Keep the WSL shell open while a preview is running. When invoking a preview directly with `wsl.exe`, keep the Docker command in the foreground so WSL stays up. Verify the preview from Windows.

## Architecture diagrams

For repositories using LikeC4, use the checked-in model as the source of truth. Use the repository's model paths, workflow and pinned LikeC4 version. Treat diagram outputs that CI generates as generated files. When the workflow uses Docker, use the matching image for local validation and preview.

Before finishing a code change, check whether it adds, removes or renames a project, project reference, database, queue, cache, external API, call between services, or deployable unit. If it does, update the model in the same pull request. Base every element and relationship on code or configuration you have read. If CI checks .NET project mappings, give each scanned project exactly one element with a repository-relative `csproj` metadata value and represent every scanned project reference. Fix architecture check failures. If there is no architecture impact, use “No architecture change” in the pull request description where the repository requires it.

### Preview before pushing

When changing a LikeC4 model, validate it with zero warnings and start a Docker preview bound to localhost. Use polling when the sources are on a Windows drive. Confirm the preview loads, share the URL and the views that changed, and wait for approval before pushing or updating a pull request. Revalidate requested changes and await approval again. If the matching image or Docker engine is unavailable, the preview fails, or the container name or port is in use, report the blocker and hold the push. Ask before stopping an existing process or container. Stop the preview after approval, then push the working branch.

### Database schema documentation

When a project uses SchemaSpy, generate the report in Docker from an empty disposable database built with the repository's migrations and the production database engine. Serve the static report on localhost and share the preview URL. If the repository publishes both architecture and schema documentation to one site, keep the schema under a distinct path. Keep the generator command, image versions and output paths with the project, and clean up the database containers and network after generation.

## Architecture: Feature-First and Pragmatic

- Organize .NET application code by business capability and use case. Put each endpoint, contract, validation and implementation in its slice. Put reusable feature code in the capability’s `Shared/` folder and application-wide capabilities in `Shared/<Capability>/`. Keep DbContext types in dedicated persistence folders and migrations in `Migrations/` or `Shared/Persistence/Migrations/`. Keep slice-only code in its slice. Avoid catch-all implementation files, speculative abstractions and empty folders.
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

- Mirror production feature slices and shared capabilities in test projects. Put reusable fixtures under the corresponding test `Shared/` folder. Move related tests with production code and preserve coverage, observable behavior and stable verification identities.

- Default to xUnit v3 for new test projects, using compatible runner and test SDK packages. Respect existing test frameworks in established repositories unless migration is requested.
- Test names should communicate behavior, preferably `Given_Condition_When_Action_Then_Outcome`, or equally clear descriptive names. Use `[Fact]` and `[Theory]` with meaningful cases.
- Follow Arrange / Act / Assert; test observable outcomes, boundary conditions, invalid input, cancellation, authorization, concurrency, and failure paths as relevant.
- Prefer fast, deterministic unit tests for business behavior. Mock external boundaries, not the system under test; avoid overspecifying implementation details. Prefer simple fakes over elaborate mocking setups.
- Add focused integration tests for Minimal API HTTP contracts, EF Core persistence/query behavior, migrations, and external integration boundaries. Use `WebApplicationFactory` where appropriate.
- Prefer `FakeTimeProvider` for temporal behavior. Coordinate asynchronous readiness and timer registration before advancing fake time, and bound test schedules with an independent real-time watchdog. Keep real integration coverage where the obligation involves infrastructure time or concurrency.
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
- For PostgreSQL with xUnit v3, default to a lazy shared assembly Testcontainer and a uniquely named database per case. Reuse an existing compatible fixture, keep parallel test collections enabled, and pass the same case connection string to every host and session in a restart or concurrency case.
- Apply real EF Core migrations to each case database when migrations are part of the covered boundary. Start upgrade cases from an empty or explicitly historical schema. Benchmark template cloning and use it only where it preserves the verification boundary.
- Use a dedicated container for server-wide failure injection, cluster settings or role changes, incompatible extension or version requirements, and genuine multi-instance tests. Document the reason with the test.
- Dispose case hosts and connections before dropping the case database. Use bounded cleanup independent of case cancellation, and limit force or pool cleanup to the resources owned by that case. Dispose the shared maintenance data source and container at assembly teardown.
- Other database engines should reuse their compatible isolation fixtures and use Respawn or an equivalent reset where appropriate.
- If Docker or the container runtime is unavailable, report the blocker. Never silently fall back to an in-memory database.

## Testing: PowerShell and Pester

When a Pester test invokes a separate PowerShell script, define fixture responses inside the mock. Use `-ParameterFilter` to select the matching response when a command has multiple scenarios. For data-driven tests, select a self-contained response script block in the test. Avoid reading `$script:` fixture variables initialized in another file from the mock.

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
- Use structured `ILogger` templates and levels that reflect operation outcomes, material decisions, durable transitions and recoverable failures. Log safe business identifiers and native W3C trace context. Reuse valid incoming context or start a new trace, propagate it across downstream calls, and preserve the originating context for durable work and retries. Keep correlation diagnostic, exclude secrets and sensitive payloads, and report exceptions once. Test correlation at the request, downstream and restart boundaries that apply. Use .NET Activity and OpenTelemetry-compatible instrumentation.
- Use resilience policies (timeouts, retries with backoff, circuit breakers) only for appropriate transient operations; avoid retry storms and non-idempotent retries.
- Consider graceful shutdown, cancellation, bounded concurrency, and resource disposal.

## Infrastructure and delivery agent boundaries

- Azure/Bicep agents: prefer reusable modules, typed parameters, symbolic references, secure defaults, explicit scopes, consistent naming and tags; validate with Bicep build/lint and Azure deployment what-if when credentials and target scope are available. A what-if is a remote Azure evaluation, not an offline/local-only check. Never deploy without approval. For Bicep changes, use snapshot validation. For Azure Deployment Stacks, use the azure-stack-tool skill PowerShell workflow for both what-if and approved deployments.
- CI/CD agents: use least-privilege identities, pinned/approved dependencies, build-test-scan gates, environment separation, artifact provenance, and deployment approvals where warranted. Do not print secrets in logs.
- Architecture and requirements agents: establish business goals, measurable nonfunctional requirements, constraints, alternatives, and acceptance criteria before prescribing technology.

When a repository supports branch releases, release non-default branches only to a designated preview target. Use a protected release definition, a commit-bound build, a least-privilege preview identity, and isolated data and credentials. Check the preview endpoint for liveness, backing-service health, and applicable positive and negative authentication behavior. Publish the exact revision, endpoint, outcomes and skipped checks in the CI run summary. Follow the repository release runbook for triggers, environment details and approvals. Any promotion to the live environment follows its own release process.

## Agent Orchestration and Verification Workflow

Assign the `reviewer` agent a proportionate independent review before accepting work on formal models, application code, tests, infrastructure as code, or CI/CD. Provide the goal, changed artifacts, relevant requirements, and available verification evidence. A single review may cover related changes across these areas. Ask what value each addition delivers, what a new contributor must learn or maintain, and whether a simpler approach would preserve the required behavior and evidence. The primary resolves material findings in the existing review workflow.

Use the [PR review skill](skills/pr-review/SKILL.md) as the canonical template for a feature PR description. Keep its seven headings in order. Update the description when implementation, verification, or the reviewed commit changes. Link the authoritative requirements and exact run evidence. Keep detailed findings in the PR review. The primary owns the summary and specialists supply attributable findings and validate their sections.

Keep authoritative requirements, applicable formal sources, and required native configurations in the feature directory. Record change-specific findings in the PR and publish execution results as CI artifacts. Existing tools may use temporary `pr-review.md` or `pr-summary.md` in an ignored workspace when needed. Every applicable mutation review includes scope, threshold, score, killed, survived, uncovered and timeout counts, critical results and a decision. Assess each survivor with its original and changed behavior, evidence, significance, classification and disposition. Separate hypotheses from confirmed findings.

The primary assigns Markdown sections, resolves overlaps, and reviews the frozen scope, risk, named critical behaviors and test expectations before execution. Specialists read and update their assigned sections. Requirements and architecture reviewers record decisions without rewriting the approved requirements. Use feature discovery and requirement links already present in the repository. Keep inherited and system requirements under their owning feature.

Use the verification-governance Run and Check entry points for the frozen local plan. Use standard native TLC, Quint, .NET and Stryker output with short ignored TestResults/v paths. Keep attributable native evidence and its sealed provenance. Use disposable isolated roots and clean up their processes, containers and temporary working files. Prefer stock commands, review and the existing shared tools. A custom script, schema or persistent artifact requires a demonstrated assurance need.

Choose formal, design, replay, combinatorial, property-based, concurrency and security checks by approved risk and applicability. Preserve controlled schedules, real production-engine database tests, stable traceability and named critical mutation attribution. Use one stock affected-code mutation campaign where applicable, including inherited regression. Enable a supported opt-in per-host EF model cache key when EF model configuration is in scope. Use a fresh worker only when a host boundary cannot isolate relevant state or the combined result remains ambiguous.

Incidental troubleshooting shares a single clock and stops after 10 minutes or two supported attempts. Consult official documentation and published known issues. Third-party implementation, runtime internals and dependency binary investigations require explicit approval. Preserve failed, blocked, pending and inapplicable states, and keep local, hosted and external acceptance separate.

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
