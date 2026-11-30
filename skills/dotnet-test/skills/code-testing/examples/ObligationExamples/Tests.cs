using System.Collections.Concurrent;
using Hedgehog.Linq;
using Xunit;

namespace ObligationExamples;

public sealed class Tests(ITestOutputHelper output)
{
    [Fact, Trait("Obligation", "OBL-DET-01")]
    public void Deterministic()
    {
        var counter = new Counter();
        Assert.False(counter.TryAdd(0));
        Assert.Equal(0, counter.Value);
    }

    [Fact, Trait("Obligation", "OBL-PROP-01")]
    public void Property()
    {
        const int budget = 500;
        const ulong seed = 59;
        var interior = Gen.Int32(Hedgehog.Linq.Range.Constant(-100, 100));
        var edge = Gen.Item(int.MinValue, -1, 0, 1, 100, int.MaxValue);
        var input = from useEdge in Gen.Bool
                    from amount in useEdge ? edge : interior
                    select amount;
        var successful = 0;
        var commands = input.Array(Hedgehog.Linq.Range.Constant(1, 10));
        var property = from amounts in commands.ForAll()
                       select Evaluate(amounts);
        var config = Hedgehog.PropertyConfig.withSeed(Hedgehog.SeedModule.from(seed),
            Hedgehog.PropertyConfig.Default.WithTests(budget));
        output.WriteLine($"seed={seed}; budget={budget}");
        property.Check(config);
        Assert.Equal(budget, successful);
        output.WriteLine($"successfulEvaluations={successful}; discarded=0");

        bool Evaluate(int[] amounts)
        {
            var counter = new Counter();
            long expected = 0;
            foreach (int amount in amounts)
            {
                expected += Math.Max(0, amount);
                if (counter.TryAdd(amount) != (amount > 0) || counter.Value != expected) return false;
            }
            successful++;
            return true;
        }
    }

    [Fact, Trait("Obligation", "OBL-STATE-01")]
    public void StateTransition()
    {
        var counter = new Counter();
        foreach (var (amount, accepted, expected) in new[] { (3, true, 3), (-1, false, 3), (2, true, 5) })
        {
            Assert.Equal(accepted, counter.TryAdd(amount));
            Assert.Equal(expected, counter.Value);
        }
    }

    [Fact, Trait("Obligation", "OBL-REPLAY-01")]
    public async Task TraceReplay()
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var counter = new Counter();
        var effects = new ConcurrentQueue<int>();
        const int seed = 59;
        string[] parallel = new Random(seed).Next(2) == 0 ? ["add-2", "add-3"] : ["add-3", "add-2"];
        output.WriteLine($"trace=TRACE-FIXTURE-01; seed={seed}; launch={string.Join(",", parallel)}");
        var operations = new Dictionary<string, Action>(StringComparer.Ordinal)
        {
            ["reject"] = () => Assert.False(counter.TryAdd(-1)),
            ["add-2"] = () => Dispatch(() => 2),
            ["add-3"] = () => Dispatch(() => 3),
            ["failure"] = () => Assert.Throws<IOException>(() => Dispatch(() => throw new IOException("fixture failure")))
        };
        var operationsById = operations.ToDictionary(entry => entry.Key,
            entry => (Func<CancellationToken, Task>)(async token =>
            {
                await Task.Yield();
                token.ThrowIfCancellationRequested();
                entry.Value();
            }));
        await Replay.Run<(int Value, int[] Effects)>(
            [new(["reject"], (0, [])), new(parallel, (5, [2, 3])), new(["failure"], (5, [2, 3]))],
            operationsById,
            (expected, _) =>
            {
                Assert.Equal(expected.Value, counter.Value);
                Assert.Equal(expected.Effects, effects.Order().ToArray());
                return Task.CompletedTask;
            },
            timeout.Token);

        void Dispatch(Func<int> readAmount)
        {
            int amount = readAmount();
            Assert.True(counter.TryAdd(amount));
            effects.Enqueue(amount);
        }
    }

    [Fact, Trait("Obligation", "OBL-CONC-01")]
    public async Task Concurrency()
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var token = timeout.Token;
        var counter = new Counter();
        var ready = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        int arrivals = 0;
        var workers = Task.WhenAll(Add(), Add());
        try
        {
            await ready.Task.WaitAsync(token);
            Assert.Equal(0, counter.Value);
            output.WriteLine("schedule=both-at-start,observe-zero,release,join");
        }
        finally
        {
            release.TrySetResult();
            await workers;
        }
        Assert.Equal(2, counter.Value);

        async Task Add()
        {
            if (Interlocked.Increment(ref arrivals) == 2) ready.SetResult();
            await release.Task.WaitAsync(token);
            Assert.True(counter.TryAdd(1));
        }
    }
}

internal sealed record Step<T>(string[] Actions, T Observation);

internal static class Replay
{
    internal static async Task Run<T>(IReadOnlyList<Step<T>> steps,
        IReadOnlyDictionary<string, Func<CancellationToken, Task>> operations,
        Func<T, CancellationToken, Task> observe,
        CancellationToken token)
    {
        foreach (string action in steps.SelectMany(step => step.Actions))
        {
            if (!operations.ContainsKey(action)) throw new InvalidOperationException($"Unmapped action {action}");
        }
        foreach (var step in steps)
        {
            token.ThrowIfCancellationRequested();
            await Task.WhenAll(step.Actions.Select(async action => await operations[action](token)));
            await observe(step.Observation, token);
        }
    }
}
