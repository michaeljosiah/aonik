using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;

namespace Aonik.Scanning;

/// <summary>Authenticated scanner protocol. Only exact 204/422 responses are authoritative; redirects and everything else fail closed.</summary>
public sealed class RemoteScanClient(HttpClient client) : IDisposable
{
    public void Dispose() => client.Dispose();

    public static bool IsValidEndpoint(Uri endpoint) =>
        endpoint.IsAbsoluteUri && endpoint.Scheme == Uri.UriSchemeHttps && endpoint.Port == 443 &&
        endpoint.HostNameType == UriHostNameType.Dns && !string.IsNullOrWhiteSpace(endpoint.Host) &&
        endpoint.AbsolutePath == "/v1/scan" && endpoint.UserInfo.Length == 0 &&
        endpoint.Query.Length == 0 && endpoint.Fragment.Length == 0;

    public async Task<ScanVerdict> ScanAsync(
        byte[] content, Uri endpoint, Func<CancellationToken, Task<string>> fetchToken,
        TimeSpan timeout, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (!IsValidEndpoint(endpoint) || content.Length is 0 or > ScanLimits.MaximumInputBytes ||
            timeout <= TimeSpan.Zero || timeout > TimeSpan.FromSeconds(30))
            return ScanVerdict.Unavailable;
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        budget.CancelAfter(timeout);
        try
        {
            var token = await fetchToken(budget.Token);
            if (string.IsNullOrWhiteSpace(token))
                return ScanVerdict.Unavailable;
            using var request = new HttpRequestMessage(HttpMethod.Post, endpoint);
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
            request.Content = new ByteArrayContent(content);
            request.Content.Headers.ContentType = new MediaTypeHeaderValue("application/octet-stream");
            using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, budget.Token);
            // Never accept generic 200, malformed, redirect or proxy pages as clean.
            return response.StatusCode switch
            {
                HttpStatusCode.NoContent => ScanVerdict.Clean,
                HttpStatusCode.UnprocessableEntity => ScanVerdict.Unsafe,
                _ => ScanVerdict.Unavailable
            };
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            return ScanVerdict.Unavailable;
        }
        catch (Exception ex) when (ex is HttpRequestException or IOException or InvalidOperationException or FormatException)
        {
            return ScanVerdict.Unavailable;
        }
    }

    /// <summary>Validate every DNS result, pin the connected address, preserve normal TLS certificate/hostname verification.</summary>
    public static SocketsHttpHandler CreatePrivateHandler() => new()
    {
        AllowAutoRedirect = false,
        UseProxy = false,
        PooledConnectionLifetime = TimeSpan.FromMinutes(2),
        ConnectCallback = async (context, token) =>
        {
            var addresses = await Dns.GetHostAddressesAsync(context.DnsEndPoint.Host, token);
            // Loopback is valid for local clamd only, never for a shared HTTPS scanner.
            if (addresses.Length == 0 || addresses.Any(ip => !ClamdTransport.IsPrivate(ip) ||
                    IPAddress.IsLoopback(ip.IsIPv4MappedToIPv6 ? ip.MapToIPv4() : ip)))
                throw new HttpRequestException("Scanner endpoint unavailable.");
            var socket = new Socket(addresses[0].AddressFamily, SocketType.Stream, ProtocolType.Tcp);
            try
            {
                await socket.ConnectAsync(new IPEndPoint(addresses[0], context.DnsEndPoint.Port), token);
                return new NetworkStream(socket, ownsSocket: true);
            }
            catch { socket.Dispose(); throw; }
        }
    };
}
