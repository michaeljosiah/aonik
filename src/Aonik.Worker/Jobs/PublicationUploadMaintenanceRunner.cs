using Aonik.Publishing.Services;
using Aonik.SharedKernel.Abstractions.Multitenancy;

namespace Aonik.Worker.Jobs;

/// <summary>One ownership-preserving maintenance sweep, shared by continuous and finite hosts.</summary>
internal sealed class PublicationUploadMaintenanceRunner(IServiceScopeFactory scopes)
{
    public async Task SweepAsync(CancellationToken cancellationToken)
    {
        await using var discovery = scopes.CreateAsyncScope();
        var tenants = await discovery.ServiceProvider
            .GetRequiredService<IPublicationUploadMaintenance>().FindTenantsAsync(cancellationToken);
        foreach (var tenant in tenants)
        {
            cancellationToken.ThrowIfCancellationRequested();
            await using var scope = scopes.CreateAsyncScope();
            var context = scope.ServiceProvider.GetRequiredService<ITenantContext>();
            context.TenantId = tenant;
            context.ResolutionSource = "publication-upload-maintenance";
            await scope.ServiceProvider.GetRequiredService<IPublicationUploadMaintenance>()
                .SweepAsync(cancellationToken);
        }
    }
}
