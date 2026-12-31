namespace Aonik.Infrastructure.Messaging.Outbox;

/// <summary>
/// One finite drain of eligible outbox rows. A quiescent result means no row was
/// claimable at that instant, not that delayed retries or another drainer's leases
/// are absent. The caller must arrange an independent reconciliation wake.
/// </summary>
public static class BoundedOutboxDrain
{
    public static async Task<OutboxDrainResult> RunAsync(
        Func<CancellationToken, Task<int>> processBatch,
        int maxBatches,
        TimeSpan timeBudget,
        CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(processBatch);
        if (maxBatches is < 1 or > 1000)
            throw new ArgumentOutOfRangeException(nameof(maxBatches));
        if (timeBudget <= TimeSpan.Zero || timeBudget > TimeSpan.FromHours(1))
            throw new ArgumentOutOfRangeException(nameof(timeBudget));

        using var budget = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        budget.CancelAfter(timeBudget);
        var batches = 0;
        long attempted = 0;
        try
        {
            while (batches < maxBatches)
            {
                budget.Token.ThrowIfCancellationRequested();
                var count = await processBatch(budget.Token);
                if (count < 0)
                    throw new InvalidOperationException("The outbox processor returned a negative batch count.");
                batches++;
                attempted += count;
                // ProcessBatchAsync may return a partial count after cancellation.
                // Never confuse a partial/zero cancelled batch with quiescence.
                budget.Token.ThrowIfCancellationRequested();
                if (count == 0)
                    return new(OutboxDrainOutcome.Quiescent, batches, attempted);
            }
            return new(OutboxDrainOutcome.BatchBudgetReached, batches, attempted);
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested && budget.IsCancellationRequested)
        {
            return new(OutboxDrainOutcome.TimeBudgetReached, batches, attempted);
        }
    }
}

public enum OutboxDrainOutcome
{
    Quiescent,
    BatchBudgetReached,
    TimeBudgetReached
}

public sealed record OutboxDrainResult(OutboxDrainOutcome Outcome, int Batches, long Attempted);
