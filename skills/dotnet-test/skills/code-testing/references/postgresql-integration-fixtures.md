# Shared PostgreSQL fixtures for xUnit v3

Use one lazy assembly fixture for the PostgreSQL Testcontainer and one independently named database per test case. Use the same PostgreSQL major version as production. Keep parallel test collections enabled and keep the assembly fixture thread-safe. Each test instance, including each theory row, owns its database lease. Tests that need no database leave the container unstarted.

## Fixture and case lifetime

Register the fixture once. Inject it into a test class or retrieve it asynchronously from the xUnit v3 test context in a shared base class. Start Docker work on first database allocation. A fixture-owned startup deadline bounds the shared start. Individual tests can cancel their wait without canceling startup for siblings.

```csharp
[assembly: AssemblyFixture(typeof(PostgreSqlAssemblyFixture))]

public sealed class RestartTests(PostgreSqlAssemblyFixture postgres)
{
    [Fact]
    public async Task Restarted_host_reads_committed_state()
    {
        var cancellation = TestContext.Current.CancellationToken;
        await using var database = await postgres.CreateDatabaseAsync(cancellation);
        await using (var first = CreateFactory(database.ConnectionString))
        {
            // Write and verify through the first real application host.
        }

        await using var second = CreateFactory(database.ConnectionString);
        // Verify the same persisted state through a fresh host.
    }
}
```

`CreateFactory` is the application's standard `WebApplicationFactory<Program>` helper with a per-host data source configured for that database. For overlapping actors, keep multiple factories and sessions alive together with the same case connection string.

The fixture's allocator uses a maintenance connection to `postgres`, waits for the shared startup and creates a database from `template0`. Use a fixture-generated identifier such as `products_test_{Guid.NewGuid():N}` and safely quote identifiers. Derive a case connection string from the original Testcontainers options because Npgsql can redact credentials on a live connection or data source. Dispose each case's factory and raw connections before issuing the targeted database drop. Keep raw diagnostic connections unpooled or dispose a case-owned data source.

```sql
CREATE DATABASE "products_test_<generated_id>" TEMPLATE template0;
DROP DATABASE IF EXISTS "products_test_<generated_id>" WITH (FORCE);
```

Use bounded administrative commands and a cleanup deadline independent of case cancellation. Limit forced session termination to the allocated database. Preserve both errors if creation and compensating cleanup fail. Ensure partial startup failure disposes the owned container even when xUnit does not call the failed test instance's teardown. Dispose the fixture's maintenance data source and the shared container at assembly teardown. Keep Testcontainers resource reaping enabled for interrupted processes. Leave pools, catalogs and container state owned by sibling tests alone.

## Preserve the verification boundary

Apply real application migrations to the case database. For upgrade tests prepare an empty or explicitly historical schema before startup. PostgreSQL template cloning can reduce provisioning time. Benchmark empty create, first usable host, cleanup and template preparation. Use a pre-migrated template only where reuse preserves the test oracle. Keep migrations and any affected native mutation cases on pristine databases. Close template sessions before cloning and account for setup amortization per assembly execution. Stryker MTP may execute the same assembly more than once in an OS worker, with a new fixture lifetime per execution. Measure container starts and execution time before claiming process-level reuse.

Keep a dedicated container for cases that stop the PostgreSQL server, change cluster-wide roles or settings, depend on extensions or engine versions incompatible with siblings, or require distinct instances. Document the exception next to the fixture selection. An isolated database still supports application restarts, competing writes, database-local failure injection and schema upgrades.

Verify two cases can coexist on the same server with different databases. Hold a transaction in one case while observing rows, sequences and migration history in the other. Drop one case while another remains live and verify it can still query or restart a host. Track before/after wall time, container start and disposal, database creation and drop, application migration and failed/skipped cases. Keep mutation scope, test identities and assertions the same for performance comparisons.
