using FastEndpoints;
using Microsoft.Extensions.Options;

using Aonik.PersonalFinance.Services;
using Aonik.SharedKernel.Abstractions.Multitenancy;
using Aonik.SharedKernel.Modules;

namespace Aonik.PersonalFinance.Endpoints;

internal sealed record DesktopBankProvider(string Provider, string Handoff, bool Sandbox);

internal sealed class ListDesktopBankProvidersEndpoint(
    ITenantProvider tenant,
    IModuleGate modules,
    IOptions<PlaidAccountLinkOptions> options) : EndpointWithoutRequest<DesktopBankProvider[]>
{
    public override void Configure()
    {
        Get("/personal-finance/account-links/desktop-providers");
        Policies("UserPolicy");
    }

    public override async Task HandleAsync(CancellationToken ct)
    {
        await modules.EnsureEnabledAsync(tenant.GetCurrentTenantId(), ModuleIds.PersonalFinance, ct);
        var plaid = options.Value;
        var sandbox = Uri.TryCreate(plaid.BaseUrl, UriKind.Absolute, out var uri) && uri.Host == "sandbox.plaid.com";
        DesktopBankProvider[] available = plaid.IsConfigured()
            ? [new("Plaid", "hosted", sandbox)]
            : [];
        await Send.OkAsync(available, ct);
    }
}
