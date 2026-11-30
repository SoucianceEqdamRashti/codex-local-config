using Microsoft.EntityFrameworkCore;
using Testcontainers.PostgreSql;
using Xunit;

namespace ConcurrencyExamples;

public sealed class OptimisticConcurrencyTests(ITestOutputHelper output)
{
    [Fact, Trait("Obligation", "OBL-PG-01")]
    public async Task BothWritersReadOriginalVersion_OnlyFirstWriteAndItsOutboxRowCommit()
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromMinutes(2));
        var token = timeout.Token;
        await using var container = new PostgreSqlBuilder("postgres:17-alpine").Build();
        await container.StartAsync(token);
        var options = new DbContextOptionsBuilder<Store>().UseNpgsql(container.GetConnectionString()).Options;
        await using (var setup = new Store(options))
        {
            // Standalone fixture with no shipped application migrations.
            await setup.Database.EnsureCreatedAsync(token);
            setup.Accounts.Add(new Account { Id = 1, Balance = 10, Version = 1 });
            await setup.SaveChangesAsync(token);
        }

        const int seed = 59;
        int first = new Random(seed).Next(2);
        var arrivals = new[] { NewSignal(), NewSignal() };
        var gates = new[] { NewSignal(), NewSignal() };
        Task<bool>[] writers = [Write(0), Write(1)];
        try
        {
            await Task.WhenAll(arrivals.Select(signal => signal.Task)).WaitAsync(token);
            await AssertStore(10, 1, []);
            output.WriteLine($"seed={seed}; both read version 1; release {first} then {1 - first}");
            gates[first].SetResult();
            Assert.True(await writers[first]);
            await AssertStore(11 + first, 2, [first + 1]);

            gates[1 - first].SetResult();
            Assert.False(await writers[1 - first]);
            await AssertStore(11 + first, 2, [first + 1]);
        }
        finally
        {
            await timeout.CancelAsync();
            try { await Task.WhenAll(writers); }
            catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        }

        async Task<bool> Write(int actor)
        {
            await using var context = new Store(options);
            var row = await context.Accounts.SingleAsync(token);
            Assert.Equal(1, row.Version);
            row.Balance += actor + 1;
            row.Version++;
            context.Outbox.Add(new OutboxRow { Id = actor + 1 });
            arrivals[actor].SetResult();
            await gates[actor].Task.WaitAsync(token);
            try
            {
                await context.SaveChangesAsync(token);
                return true;
            }
            catch (DbUpdateConcurrencyException)
            {
                return false;
            }
        }

        async Task AssertStore(int balance, int version, int[] effectIds)
        {
            await using var observer = new Store(options);
            var row = await observer.Accounts.AsNoTracking().SingleAsync(token);
            Assert.Equal(balance, row.Balance);
            Assert.Equal(version, row.Version);
            Assert.Equal(effectIds, await observer.Outbox.AsNoTracking().OrderBy(x => x.Id).Select(x => x.Id).ToArrayAsync(token));
        }

        static TaskCompletionSource NewSignal() => new(TaskCreationOptions.RunContinuationsAsynchronously);
    }

    private sealed class Store(DbContextOptions<Store> options) : DbContext(options)
    {
        public DbSet<Account> Accounts => Set<Account>();
        public DbSet<OutboxRow> Outbox => Set<OutboxRow>();

        protected override void OnModelCreating(ModelBuilder builder) =>
            builder.Entity<Account>().Property(x => x.Version).IsConcurrencyToken();
    }

    private sealed class Account
    {
        public int Id { get; set; }
        public int Balance { get; set; }
        public int Version { get; set; }
    }

    private sealed class OutboxRow
    {
        public int Id { get; set; }
    }
}
