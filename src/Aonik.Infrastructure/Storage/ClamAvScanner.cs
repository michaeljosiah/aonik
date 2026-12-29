using Aonik.Scanning;
using Azure.Core;
using Azure.Identity;
using Microsoft.Extensions.Options;
using Aonik.Platform.Contracts.Models.ContactEnquiries;

namespace Aonik.Infrastructure.Storage;

/// <summary>Preserves the local fail-closed scanner; authenticated shared scanning is an explicit opt-in.</summary>
internal sealed class ClamAvScanner(IOptions<ClamAvOptions> options, RemoteScanClient? remoteClient = null)
{
    private static readonly Lazy<ManagedIdentityCredential> ManagedIdentity = new(() => new ManagedIdentityCredential());

    public async Task ScanAsync(byte[] content, CancellationToken cancellationToken = default)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var settings = options.Value;
        if (!settings.Enabled || settings.TimeoutSeconds is < 1 or > 30)
            throw Unavailable();
        if (string.Equals(settings.Mode, "Local", StringComparison.OrdinalIgnoreCase) &&
            (string.IsNullOrWhiteSpace(settings.Host) || settings.Host.Length > 253 || settings.Port is < 1 or > 65535))
            throw Unavailable();
        if (content.Length is 0 or > ContactImageProcessor.MaximumInputBytes)
            throw new ContactImageValidationException("image_size", "Choose an image no larger than 10 MB.");

        ScanVerdict verdict;
        if (string.Equals(settings.Mode, "Local", StringComparison.OrdinalIgnoreCase))
        {
            verdict = await ClamdTransport.ScanAsync(content, settings.Host, settings.Port,
                TimeSpan.FromSeconds(settings.TimeoutSeconds), cancellationToken);
        }
        else if (string.Equals(settings.Mode, "Remote", StringComparison.OrdinalIgnoreCase))
        {
            if (remoteClient is null || !Uri.TryCreate(settings.RemoteEndpoint, UriKind.Absolute, out var endpoint)
                || !RemoteScanClient.IsValidEndpoint(endpoint) || !Guid.TryParse(settings.RemoteAudienceClientId, out var audience)
                || audience == Guid.Empty)
                throw Unavailable();
            try
            {
                verdict = await remoteClient.ScanAsync(content, endpoint, async token =>
                {
                    var accessToken = await ManagedIdentity.Value.GetTokenAsync(
                        new TokenRequestContext([$"api://{audience:D}/.default"]), token);
                    return accessToken.Token;
                }, TimeSpan.FromSeconds(settings.TimeoutSeconds), cancellationToken);
            }
            catch (AuthenticationFailedException)
            {
                throw Unavailable();
            }
        }
        else
        {
            throw Unavailable();
        }

        if (verdict == ScanVerdict.Clean)
            return;
        if (verdict == ScanVerdict.Unsafe)
            throw new ContactImageValidationException("image_unsafe", "This image did not pass the security check. Choose another image.");
        throw Unavailable();
    }

    private static ContactEnquiryUnavailableException Unavailable() =>
        new("Image security checks are temporarily unavailable. Please try again later.");
}
