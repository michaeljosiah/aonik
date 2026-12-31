using Aonik.Infrastructure.Messaging.Outbox;

namespace Aonik.Worker.Jobs;

/// <summary>
/// Preview of a finite worker mode. The continuous host remains the default;
/// scheduled guards and Quartz must continue in the existing host until the
/// independent wake/reconciliation and schedule owner are qualified.
/// </summary>
internal enum WorkerExecutionMode
{
    Continuous,
    OutboxDrain,
    PublicationMaintenance
}

internal sealed record WorkerExecutionSettings(WorkerExecutionMode Mode, int MaxBatches, int TimeoutSeconds)
{
    public static WorkerExecutionSettings Read(IConfiguration configuration, IHostEnvironment environment)
    {
        var configured = configuration["WorkerExecution:Mode"];
        var mode = string.IsNullOrWhiteSpace(configured)
            ? WorkerExecutionMode.Continuous
            : configured.ToLowerInvariant() switch
            {
                "continuous" => WorkerExecutionMode.Continuous,
                "outboxdrain" => WorkerExecutionMode.OutboxDrain,
                "publicationmaintenance" => WorkerExecutionMode.PublicationMaintenance,
                _ => throw new InvalidOperationException("Unknown WorkerExecution mode.")
            };
        if (mode != WorkerExecutionMode.Continuous &&
            !environment.IsEnvironment("dev") && !environment.IsDevelopment())
            throw new InvalidOperationException("Finite worker modes are development-only until qualified.");
        var maxBatches = configuration.GetValue("WorkerExecution:MaxBatches", 20);
        var timeout = configuration.GetValue("WorkerExecution:TimeoutSeconds", 120);
        if (maxBatches is < 1 or > 1000 || timeout is < 1 or > 3600)
            throw new InvalidOperationException("WorkerExecution limits are outside the allowed range.");
        return new(mode, maxBatches, timeout);
    }
}

internal sealed class FiniteWorkerExitStatus
{
    // Nonzero unless the finite handler explicitly completes.
    public int ExitCode { get; set; } = 1;
}

internal sealed class FiniteWorkerHostedService(
    WorkerExecutionSettings settings,
    OutboxProcessor outbox,
    PublicationUploadMaintenanceRunner publicationMaintenance,
    FiniteWorkerExitStatus exitStatus,
    IHostApplicationLifetime lifetime,
    ILogger<FiniteWorkerHostedService> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        try
        {
            var limit = TimeSpan.FromSeconds(settings.TimeoutSeconds);
            switch (settings.Mode)
            {
                case WorkerExecutionMode.OutboxDrain:
                    var result = await BoundedOutboxDrain.RunAsync(outbox.ProcessBatchAsync,
                        settings.MaxBatches, limit, stoppingToken);
                    logger.LogInformation("Finite outbox drain: {Outcome}, {Batches} batches, {Attempts} attempts.",
                        result.Outcome, result.Batches, result.Attempted);
                    // A nonzero exit signals that another bounded execution may be needed;
                    // it must never mean a claim or a delayed retry has been discarded.
                    exitStatus.ExitCode = result.Outcome == OutboxDrainOutcome.Quiescent ? 0 : 2;
                    break;

                case WorkerExecutionMode.PublicationMaintenance:
                    using (var budget = CancellationTokenSource.CreateLinkedTokenSource(stoppingToken))
                    {
                        budget.CancelAfter(limit);
                        await publicationMaintenance.SweepAsync(budget.Token);
                        budget.Token.ThrowIfCancellationRequested();
                    }
                    exitStatus.ExitCode = 0;
                    break;

                default:
                    throw new InvalidOperationException("Finite hosted service does not run in continuous mode.");
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
            logger.LogWarning("Finite worker cancelled during shutdown; incomplete work remains recoverable.");
        }
        catch (OperationCanceledException)
        {
            logger.LogWarning("Finite worker reached its time budget; incomplete work remains recoverable.");
            exitStatus.ExitCode = 2;
        }
        catch (Exception ex)
        {
            logger.LogError(ex, "Finite worker execution failed.");
        }
        finally
        {
            lifetime.StopApplication();
        }
    }
}
