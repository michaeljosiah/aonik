using Aonik.Infrastructure.Messaging.Outbox;
using FluentAssertions;

namespace Aonik.Infrastructure.Tests.Messaging;

public class BoundedOutboxDrainTests
{
    [Fact]
    public async Task DrainsUntilNoEligibleRows()
    {
        var counts = new Queue<int>([50, 3, 0]);
        var result = await BoundedOutboxDrain.RunAsync(
            _ => Task.FromResult(counts.Dequeue()), 10, TimeSpan.FromSeconds(5), default);
        result.Should().Be(new OutboxDrainResult(OutboxDrainOutcome.Quiescent, 3, 53));
    }

    [Fact]
    public async Task BatchBudgetDoesNotClaimQuiescence()
    {
        var result = await BoundedOutboxDrain.RunAsync(
            _ => Task.FromResult(50), 2, TimeSpan.FromSeconds(5), default);
        result.Should().Be(new OutboxDrainResult(OutboxDrainOutcome.BatchBudgetReached, 2, 100));
    }

    [Fact]
    public async Task TimeBudgetIsNotQuiescenceEvenIfProcessorReturnsZeroAfterCancellation()
    {
        var result = await BoundedOutboxDrain.RunAsync(async token =>
        {
            try { await Task.Delay(Timeout.InfiniteTimeSpan, token); }
            catch (OperationCanceledException) { }
            return 0;
        }, 10, TimeSpan.FromMilliseconds(80), default);
        result.Outcome.Should().Be(OutboxDrainOutcome.TimeBudgetReached);
    }

    [Fact]
    public async Task CallerCancellationPropagates()
    {
        using var cancelled = new CancellationTokenSource();
        await cancelled.CancelAsync();
        var action = () => BoundedOutboxDrain.RunAsync(
            _ => Task.FromResult(0), 2, TimeSpan.FromSeconds(5), cancelled.Token);
        await action.Should().ThrowAsync<OperationCanceledException>();
    }

    [Fact]
    public async Task ProcessorFailurePropagates()
    {
        var action = () => BoundedOutboxDrain.RunAsync(
            _ => throw new InvalidOperationException("test"), 2, TimeSpan.FromSeconds(5), default);
        await action.Should().ThrowAsync<InvalidOperationException>();
    }
}
