namespace ObligationExamples;

public sealed class Counter
{
    private long value;
    public long Value => Volatile.Read(ref value);

    public bool TryAdd(int amount)
    {
        if (amount <= 0) return false;
        Interlocked.Add(ref value, amount);
        return true;
    }
}
