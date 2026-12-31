using System.Buffers.Binary;
using System.Globalization;
using System.IdentityModel.Tokens.Jwt;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Security.Claims;
using System.Text;
using Aonik.ScanGateway;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.IdentityModel.Protocols;
using Microsoft.IdentityModel.Protocols.OpenIdConnect;
using Microsoft.IdentityModel.Tokens;

namespace Aonik.Scanning.Tests;

public sealed class GatewayHttpTests
{
    private const string Tenant = "11111111-1111-4111-8111-111111111111";
    private const string Audience = "11111111-1111-4111-8111-222222222222";
    private const string Caller = "22222222-2222-4222-8222-222222222222";
    private const string Other = "33333333-3333-4333-8333-333333333333";
    private static readonly SymmetricSecurityKey SigningKey = new(
        Encoding.UTF8.GetBytes("test-only-signing-key-not-a-real-credential-4711"));
    private static string Issuer => $"https://login.microsoftonline.com/{Tenant}/v2.0";

    [Fact]
    public async Task AuthenticatedEndpointRejectsMissingCredentialsAndWrongCaller()
    {
        await using var peer = new ScriptedDaemon("stream: OK\0", true);
        await using var app = await CreateApp(peer.Port);
        using var client = app.GetTestClient();
        using var anonymous = await client.PostAsync("/v1/scan", Content([1]));
        Assert.Equal(HttpStatusCode.Unauthorized, anonymous.StatusCode);
        using var wrongCaller = await Send(client, Other, true, [1]);
        Assert.Equal(HttpStatusCode.Forbidden, wrongCaller.StatusCode);
        using var missingRole = await Send(client, Caller, false, [1]);
        Assert.Equal(HttpStatusCode.Forbidden, missingRole.StatusCode);
        Assert.Equal(0, peer.Connections);
    }

    [Fact]
    public async Task SignedAllowedTokenReachesRequestValidationButWrongShapeRejected()
    {
        await using var peer = new ScriptedDaemon("stream: OK\0", true);
        await using var app = await CreateApp(peer.Port);
        using var client = app.GetTestClient();
        using var request = new HttpRequestMessage(HttpMethod.Post, "/v1/scan");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", Token(Caller, true));
        request.Content = new StringContent("unsuitable");
        using var response = await client.SendAsync(request);
        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        Assert.Equal(0, peer.Connections);
    }

    [Theory]
    [InlineData("stream: OK\0", true, HttpStatusCode.NoContent)]
    [InlineData("stream: Synthetic.Virus FOUND\0", true, HttpStatusCode.UnprocessableEntity)]
    [InlineData("stream: NOT OK\0", true, HttpStatusCode.ServiceUnavailable)]
    [InlineData("stream: OK\0", false, HttpStatusCode.ServiceUnavailable)]
    public async Task AuthenticatedScanUsesFreshDaemonAndRequiresExplicitVerdict(
        string verdict, bool fresh, HttpStatusCode expected)
    {
        await using var peer = new ScriptedDaemon(verdict, fresh);
        await using var app = await CreateApp(peer.Port);
        using var client = app.GetTestClient();
        byte[] bytes = [1, 2, 3, 4];
        using var response = await Send(client, Caller, true, bytes);
        Assert.Equal(expected, response.StatusCode);
        Assert.Equal(fresh ? 2 : 1, peer.Connections);
        if (fresh)
            Assert.Equal(bytes, peer.Received);
        else
            Assert.Null(peer.Received);
    }

    private static async Task<WebApplication> CreateApp(int daemonPort)
    {
        var builder = WebApplication.CreateBuilder(new WebApplicationOptions { EnvironmentName = "Testing" });
        builder.WebHost.UseTestServer();
        builder.Configuration.AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["Scanner:TenantId"] = Tenant,
            ["Scanner:AudienceClientId"] = Audience,
            ["Scanner:AllowedCallerObjectIds:0"] = Caller,
            ["Scanner:LocalClamdPort"] = daemonPort.ToString(CultureInfo.InvariantCulture),
            ["Scanner:TimeoutSeconds"] = "10"
        });
        GatewayApplication.Configure(builder);
        builder.Services.PostConfigure<JwtBearerOptions>(JwtBearerDefaults.AuthenticationScheme, options =>
        {
            var metadata = new OpenIdConnectConfiguration { Issuer = Issuer };
            metadata.SigningKeys.Add(SigningKey);
            options.ConfigurationManager = new StaticConfigurationManager<OpenIdConnectConfiguration>(metadata);
            options.TokenValidationParameters.IssuerSigningKey = SigningKey;
        });
        var app = builder.Build();
        GatewayApplication.MapRoutes(app);
        await app.StartAsync();
        return app;
    }

    private static HttpContent Content(byte[] bytes)
    {
        var body = new ByteArrayContent(bytes);
        body.Headers.ContentType = new MediaTypeHeaderValue("application/octet-stream");
        return body;
    }

    private static async Task<HttpResponseMessage> Send(HttpClient client, string caller, bool role, byte[] bytes)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, "/v1/scan");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", Token(caller, role));
        request.Content = Content(bytes);
        return await client.SendAsync(request);
    }

    private static string Token(string caller, bool role)
    {
        var claims = new List<Claim> { new("tid", Tenant), new("oid", caller) };
        if (role) claims.Add(new("roles", "Scan.Execute"));
        var token = new JwtSecurityToken(Issuer, Audience, claims, DateTime.UtcNow.AddMinutes(-1),
            DateTime.UtcNow.AddMinutes(1), new SigningCredentials(SigningKey, SecurityAlgorithms.HmacSha256));
        return new JwtSecurityTokenHandler().WriteToken(token);
    }

    private sealed class ScriptedDaemon : IAsyncDisposable
    {
        private readonly TcpListener listener = new(IPAddress.Loopback, 0);
        private readonly CancellationTokenSource stop = new(TimeSpan.FromSeconds(15));
        private readonly Task server;
        private int connections;
        public int Port => ((IPEndPoint)listener.LocalEndpoint).Port;
        public int Connections => Volatile.Read(ref connections);
        public byte[]? Received { get; private set; }

        public ScriptedDaemon(string verdict, bool fresh)
        {
            listener.Start();
            server = ServeAsync(verdict, fresh);
        }

        private async Task ServeAsync(string verdict, bool fresh)
        {
            try
            {
                for (int attempt = 0; attempt < (fresh ? 2 : 1); attempt++)
                {
                    using var client = await listener.AcceptTcpClientAsync(stop.Token);
                    Interlocked.Increment(ref connections);
                    await using var stream = client.GetStream();
                    var command = new byte[attempt == 0 ? 9 : 10];
                    await stream.ReadExactlyAsync(command, stop.Token);
                    if (attempt == 0)
                    {
                        Assert.Equal("zVERSION\0"u8.ToArray(), command);
                        var timestamp = DateTimeOffset.UtcNow.AddDays(fresh ? 0 : -10)
                            .AddMinutes(-1).ToString("ddd MMM d HH:mm:ss yyyy", CultureInfo.InvariantCulture);
                        await stream.WriteAsync(Encoding.ASCII.GetBytes($"ClamAV 1.4.3/27001/{timestamp}\0"), stop.Token);
                        continue;
                    }
                    Assert.Equal("zINSTREAM\0"u8.ToArray(), command);
                    using var buffer = new MemoryStream();
                    var header = new byte[4];
                    while (true)
                    {
                        await stream.ReadExactlyAsync(header, stop.Token);
                        int length = BinaryPrimitives.ReadInt32BigEndian(header);
                        if (length == 0) break;
                        Assert.InRange(length, 1, 64 * 1024);
                        var chunk = new byte[length];
                        await stream.ReadExactlyAsync(chunk, stop.Token);
                        await buffer.WriteAsync(chunk, stop.Token);
                    }
                    Received = buffer.ToArray();
                    await stream.WriteAsync(Encoding.ASCII.GetBytes(verdict), stop.Token);
                }
            }
            catch (OperationCanceledException) when (stop.IsCancellationRequested) { }
        }

        public async ValueTask DisposeAsync()
        {
            await stop.CancelAsync();
            listener.Stop();
            await server;
            stop.Dispose();
        }
    }
}
