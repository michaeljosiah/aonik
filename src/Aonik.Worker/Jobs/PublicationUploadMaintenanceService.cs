namespace Aonik.Worker.Jobs;

/// <summary>Retires already committed, abandoned upload reservations. Never removes submitted editions.</summary>
internal sealed class PublicationUploadMaintenanceService(PublicationUploadMaintenanceRunner runner,
    ILogger<PublicationUploadMaintenanceService> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromMinutes(5));
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                await runner.SweepAsync(stoppingToken);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { break; }
            catch (Exception ex) { logger.LogError(ex, "Publication upload maintenance failed; retained objects remain owned."); }
            if (!await timer.WaitForNextTickAsync(stoppingToken)) break;
        }
    }
}
