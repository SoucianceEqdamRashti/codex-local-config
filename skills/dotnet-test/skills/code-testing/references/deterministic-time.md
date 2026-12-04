# Deterministic .NET application timing

Inject the standard clock into the application component. Keep the system clock at the composition root.

```csharp
services.AddSingleton(TimeProvider.System);

internal sealed class PublicationAttempt(TimeProvider clock)
{
    public async Task<bool> SendAsync(
        Func<CancellationToken, Task> send,
        TimeSpan limit,
        CancellationToken stoppingToken)
    {
        using var deadline = new CancellationTokenSource(limit, clock);
        using var attempt = CancellationTokenSource.CreateLinkedTokenSource(
            stoppingToken, deadline.Token);
        await send(attempt.Token);
        return !attempt.IsCancellationRequested;
    }
}
```

Use the provider overloads of `Task.Delay`, `PeriodicTimer` and `WaitAsync` where they fit. Use `GetUtcNow` for an application UTC instant and `GetTimestamp` with `GetElapsedTime` for duration. Give operationally configurable timings typed, validated options when needed. Preserve the existing values and cancellation semantics when migrating an established component.

Use `FakeTimeProvider` from `Microsoft.Extensions.TimeProvider.Testing`. In this example, calling `SendAsync` runs through timer registration before it first suspends. The test-controlled adapter then reports the linked token and holds its response. The test watchdog uses real time.

```csharp
var clock = new FakeTimeProvider();
var dispatcher = new PublicationAttempt(clock);
var deadline = TimeSpan.FromSeconds(15);
var started = new TaskCompletionSource<CancellationToken>(
    TaskCreationOptions.RunContinuationsAsynchronously);
var confirmation = new TaskCompletionSource(
    TaskCreationOptions.RunContinuationsAsynchronously);
using var watchdog = new CancellationTokenSource(TimeSpan.FromSeconds(5));

var work = dispatcher.SendAsync(token =>
{
    started.SetResult(token);
    return confirmation.Task.WaitAsync(watchdog.Token);
}, deadline, watchdog.Token);

var token = await started.Task.WaitAsync(watchdog.Token);
var tick = TimeSpan.FromTicks(1);
clock.Advance(deadline - tick);
Assert.False(token.IsCancellationRequested);
clock.Advance(tick);
Assert.True(token.IsCancellationRequested);
confirmation.SetResult();
Assert.False(await work.WaitAsync(watchdog.Token));
```

For hosted workers that register timers after asynchronous database or adapter work, establish readiness explicitly. Use an existing event or a test-only subclass of `FakeTimeProvider` that signals after `base.CreateTimer` registers a timer. Use per-test providers and wait for each timer's registration before advancing. Keep the real-time watchdog outside the fake timeline.

Use the database clock for durable timestamps, eligibility and leases that coordinate across workers. Test those paths with the actual database, separate sessions or hosts where required, and explicit SQL state observations. Infrastructure-owned timeouts and watchdogs may use real time. Document each exception and the verification boundary it requires.
