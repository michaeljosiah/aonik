using System.Net;
using Aonik.Scanning;

namespace Aonik.Scanning.Tests;

public sealed class RemoteScannerTests
{
    [Theory]
    [InlineData(HttpStatusCode.NoContent, ScanVerdict.Clean)]
    [InlineData(HttpStatusCode.UnprocessableEntity, ScanVerdict.Unsafe)]
    [InlineData(HttpStatusCode.OK, ScanVerdict.Unavailable)]
    [InlineData(HttpStatusCode.Unauthorized, ScanVerdict.Unavailable)]
    [InlineData(HttpStatusCode.Forbidden, ScanVerdict.Unavailable)]
    [InlineData(HttpStatusCode.ServiceUnavailable, ScanVerdict.Unavailable)]
    [InlineData(HttpStatusCode.Redirect, ScanVerdict.Unavailable)]
    public async Task OnlyExplicitProtocolStatusesAreAccepted(HttpStatusCode status, ScanVerdict expected)
    {
        using var handler = new ProbeHandler(status);
        using var http = new HttpClient(handler);
        using var client = new RemoteScanClient(http);
        var content = new byte[] { 7, 3, 1 };
        var actual = await client.ScanAsync(content, new Uri("https://scanner.internal.example/v1/scan"),
            _ => Task.FromResult("test-managed-identity-token"), TimeSpan.FromSeconds(2), default);
        Assert.Equal(expected, actual);
        Assert.Equal(content, handler.Received);
        Assert.Equal("Bearer", handler.Scheme);
        Assert.Equal("test-managed-identity-token", handler.Parameter);
    }

    [Theory]
    [InlineData("http://scanner.internal.example/v1/scan")]
    [InlineData("https://127.0.0.1/v1/scan")]
    [InlineData("https://scanner.internal.example/v1/scan?x=1")]
    [InlineData("https://scanner.internal.example:444/v1/scan")]
    [InlineData("https://scanner.internal.example/other")]
    public async Task RejectsInvalidEndpointWithoutTokenOrRequest(string url)
    {
        using var handler = new ProbeHandler(HttpStatusCode.NoContent);
        using var http = new HttpClient(handler);
        using var client = new RemoteScanClient(http);
        var verdict = await client.ScanAsync([1], new Uri(url),
            _ => throw new InvalidOperationException("Token must not be requested"), TimeSpan.FromSeconds(2), default);
        Assert.Equal(ScanVerdict.Unavailable, verdict);
        Assert.Null(handler.Received);
    }

    [Fact]
    public async Task RejectsOversizeBeforeGettingToken()
    {
        using var handler = new ProbeHandler(HttpStatusCode.NoContent);
        using var client = new RemoteScanClient(new HttpClient(handler));
        var result = await client.ScanAsync(new byte[ScanLimits.MaximumInputBytes + 1],
            new Uri("https://scanner.internal.example/v1/scan"), _ => throw new InvalidOperationException(),
            TimeSpan.FromSeconds(1), default);
        Assert.Equal(ScanVerdict.Unavailable, result);
        Assert.Null(handler.Received);
    }

    [Fact]
    public async Task TimeoutIsUnavailableAndCallerCancellationPropagates()
    {
        using var handler = new ProbeHandler(HttpStatusCode.NoContent, delay: true);
        using var client = new RemoteScanClient(new HttpClient(handler));
        var uri = new Uri("https://scanner.internal.example/v1/scan");
        var result = await client.ScanAsync([1], uri, _ => Task.FromResult("token"),
            TimeSpan.FromMilliseconds(80), default);
        Assert.Equal(ScanVerdict.Unavailable, result);
        using var cancelled = new CancellationTokenSource();
        await cancelled.CancelAsync();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => client.ScanAsync([1], uri,
            _ => Task.FromResult("token"), TimeSpan.FromSeconds(1), cancelled.Token));
    }

    [Fact]
    public void PrivateHandlerDisablesRedirectAndProxy()
    {
        using var handler = RemoteScanClient.CreatePrivateHandler();
        Assert.False(handler.AllowAutoRedirect);
        Assert.False(handler.UseProxy);
        Assert.NotNull(handler.ConnectCallback);
    }

    private sealed class ProbeHandler(HttpStatusCode status, bool delay = false) : HttpMessageHandler
    {
        public byte[]? Received { get; private set; }
        public string? Scheme { get; private set; }
        public string? Parameter { get; private set; }
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            Scheme = request.Headers.Authorization?.Scheme;
            Parameter = request.Headers.Authorization?.Parameter;
            Received = await request.Content!.ReadAsByteArrayAsync(cancellationToken);
            if (delay) await Task.Delay(Timeout.InfiniteTimeSpan, cancellationToken);
            return new HttpResponseMessage(status);
        }
    }
}
