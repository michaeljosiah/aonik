using System.Buffers.Binary;
using System.Globalization;
using System.Net;
using System.Net.Sockets;
using System.Text;

namespace Aonik.Scanning;

public enum ScanVerdict { Clean, Unsafe, Unavailable }

public static class ScanLimits
{
    public const int MaximumInputBytes = 10 * 1024 * 1024;
    public const int MaximumResponseBytes = 1024;
}

/// <summary>Clamd INSTREAM protocol. Only private endpoints are permitted; no raw daemon output escapes.</summary>
public static class ClamdTransport
{
    public static async Task<ScanVerdict> ScanAsync(
        byte[] content, string host, int port, TimeSpan timeout, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (content.Length is 0 or > ScanLimits.MaximumInputBytes ||
            !ValidEndpoint(host, port, timeout))
            return ScanVerdict.Unavailable;

        using var budget = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        budget.CancelAfter(timeout);
        try
        {
            using var client = await ConnectPrivateAsync(host, port, budget.Token);
            await using var stream = client.GetStream();
            await stream.WriteAsync("zINSTREAM\0"u8.ToArray(), budget.Token);
            var header = new byte[4];
            for (var offset = 0; offset < content.Length; offset += 64 * 1024)
            {
                var length = Math.Min(64 * 1024, content.Length - offset);
                BinaryPrimitives.WriteInt32BigEndian(header, length);
                await stream.WriteAsync(header, budget.Token);
                await stream.WriteAsync(content.AsMemory(offset, length), budget.Token);
            }
            Array.Clear(header);
            await stream.WriteAsync(header, budget.Token);
            var verdict = await ReadTerminatedAsync(stream, budget.Token);
            if (verdict == "stream: OK")
                return ScanVerdict.Clean;
            if (verdict is not null && verdict.StartsWith("stream: ", StringComparison.Ordinal)
                && verdict.EndsWith(" FOUND", StringComparison.Ordinal))
                return ScanVerdict.Unsafe;
            return ScanVerdict.Unavailable;
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            return ScanVerdict.Unavailable;
        }
        catch (Exception exception) when (exception is SocketException or IOException or InvalidOperationException)
        {
            return ScanVerdict.Unavailable;
        }
    }

    /// <summary>Require a parsable, recent signature database before scanning through the gateway.</summary>
    public static async Task<bool> HasFreshSignaturesAsync(
        string host, int port, TimeSpan timeout, TimeSpan maximumAge, DateTimeOffset utcNow,
        CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (!ValidEndpoint(host, port, timeout) || maximumAge <= TimeSpan.Zero)
            return false;
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        budget.CancelAfter(timeout);
        try
        {
            using var client = await ConnectPrivateAsync(host, port, budget.Token);
            await using var stream = client.GetStream();
            await stream.WriteAsync("zVERSION\0"u8.ToArray(), budget.Token);
            return IsFreshVersion(await ReadTerminatedAsync(stream, budget.Token), maximumAge, utcNow);
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            return false;
        }
        catch (Exception exception) when (exception is SocketException or IOException or InvalidOperationException)
        {
            return false;
        }
    }

    // The scanner image must run in UTC. An unknown or future-dated DB timestamp is not accepted.
    public static bool IsFreshVersion(string? version, TimeSpan maximumAge, DateTimeOffset utcNow)
    {
        if (version is null || !version.StartsWith("ClamAV ", StringComparison.Ordinal))
            return false;
        var parts = version.Split('/');
        if (parts.Length != 3 || !int.TryParse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture, out var db) || db <= 0)
            return false;
        var timestamp = string.Join(' ', parts[2].Split(' ', StringSplitOptions.RemoveEmptyEntries));
        if (!DateTimeOffset.TryParseExact(timestamp, "ddd MMM d HH:mm:ss yyyy", CultureInfo.InvariantCulture,
            DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var signed))
            return false;
        return signed <= utcNow && utcNow - signed <= maximumAge;
    }

    public static bool IsPrivate(IPAddress address)
    {
        if (address.IsIPv4MappedToIPv6) address = address.MapToIPv4();
        if (IPAddress.IsLoopback(address)) return true;
        var bytes = address.GetAddressBytes();
        return address.AddressFamily == AddressFamily.InterNetwork
            ? bytes[0] == 10 || bytes[0] == 172 && bytes[1] is >= 16 and <= 31 || bytes[0] == 192 && bytes[1] == 168
            : (bytes[0] & 0xfe) == 0xfc;
    }

    private static bool ValidEndpoint(string host, int port, TimeSpan timeout) =>
        !string.IsNullOrWhiteSpace(host) && host.Length <= 253 && port is >= 1 and <= 65535 &&
        timeout > TimeSpan.Zero && timeout <= TimeSpan.FromSeconds(30);

    private static async Task<TcpClient> ConnectPrivateAsync(string host, int port, CancellationToken token)
    {
        var addresses = await Dns.GetHostAddressesAsync(host, token);
        if (addresses.Length == 0 || addresses.Any(address => !IsPrivate(address)))
            throw new InvalidOperationException("Scanner endpoint unavailable.");
        var client = new TcpClient(addresses[0].AddressFamily);
        try { await client.ConnectAsync(addresses[0], port, token); return client; }
        catch { client.Dispose(); throw; }
    }

    private static async Task<string?> ReadTerminatedAsync(Stream stream, CancellationToken token)
    {
        var response = new byte[ScanLimits.MaximumResponseBytes];
        for (var offset = 0; offset < response.Length; offset++)
        {
            if (await stream.ReadAsync(response.AsMemory(offset, 1), token) == 0)
                return null;
            if (response[offset] == 0)
                return Encoding.ASCII.GetString(response, 0, offset);
        }
        return null;
    }
}
