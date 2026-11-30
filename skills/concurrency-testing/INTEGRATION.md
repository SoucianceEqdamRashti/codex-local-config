# Integration

Load this skill with the relevant test-design, trace replay and code-testing guidance. Use the approved project-root policy and validated handover. Apply concurrencyTesting, implementationVerification and evidence sections and preserve the design's assertion and schedule identifiers.

The [PostgreSQL example](examples/OptimisticConcurrencyTests.cs) uses two EF Core contexts, a barrier after both reads, seed-selected release order and a fresh observer for three snapshots. The [schedule fixture](examples/schedule.fixture.json) records the expected checkpoints and durable outbox rows. Broker delivery requires its own observations. Use application migrations in an application repository. This standalone fixture creates its own isolated schema.

From this directory, run the example on a host with Docker and the .NET 10 targeting/runtime support:

```powershell
dotnet test examples/PostgresRace.csproj --logger "trx;LogFileName=postgres-race.trx"
```

Record obligation ID, actor and key scope, provider/image digest, isolation level, seed, chosen and observed checkpoints, intermediate and durable assertions, exit code and TRX hash. Preserve copies of logs and referenced artifacts under the project and publish the concurrency gate through the [existing governance envelope](../verification-governance/references/contracts.md). Missing Docker is blocked evidence. Use the [obligation runner guidance](../dotnet-test/skills/code-testing/INTEGRATION.md) for executable test traceability.
