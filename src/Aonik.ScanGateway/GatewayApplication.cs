using Aonik.Scanning;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.IdentityModel.Tokens;

namespace Aonik.ScanGateway;

public sealed record GatewayLimits(int SignatureAgeHours, int TimeoutSeconds, int ClamdPort);

public static class GatewayApplication
{
    public static void Configure(WebApplicationBuilder builder)
    {
        var config = builder.Configuration.GetSection("Scanner");
        if (!Guid.TryParse(config["TenantId"], out var tenant) || tenant == Guid.Empty)
            throw new InvalidOperationException("Scanner tenant must be explicitly configured.");
        if (!Guid.TryParse(config["AudienceClientId"], out var audience) || audience == Guid.Empty)
            throw new InvalidOperationException("Scanner audience must be explicitly configured.");
        var callerStrings = config.GetSection("AllowedCallerObjectIds").Get<string[]>() ?? [];
        var callers = new HashSet<Guid>();
        foreach (var value in callerStrings)
        {
            if (!Guid.TryParse(value, out var caller) || caller == Guid.Empty)
                throw new InvalidOperationException("Scanner caller IDs must be valid object IDs.");
            callers.Add(caller);
        }
        if (callers.Count == 0)
            throw new InvalidOperationException("Scanner requires at least one explicitly allowed caller.");

        var signatureAgeHours = config.GetValue("MaximumSignatureAgeHours", 48);
        var scanTimeoutSeconds = config.GetValue("TimeoutSeconds", 25);
        var clamdPort = config.GetValue("LocalClamdPort", 3310);
        var concurrency = config.GetValue("MaximumConcurrentScans", 2);
        if (signatureAgeHours is < 1 or > 72 || scanTimeoutSeconds is < 1 or > 30 || concurrency is < 1 or > 4 || clamdPort is < 1 or > 65535)
            throw new InvalidOperationException("Scanner limits are outside their permitted ranges.");

        builder.WebHost.ConfigureKestrel(options => options.Limits.MaxRequestBodySize = ScanLimits.MaximumInputBytes);
        builder.Services.AddAuthentication(JwtBearerDefaults.AuthenticationScheme).AddJwtBearer(options =>
        {
            options.Authority = $"https://login.microsoftonline.com/{tenant:D}/v2.0";
            options.Audience = audience.ToString("D");
            options.MapInboundClaims = false;
            options.RequireHttpsMetadata = true;
            options.TokenValidationParameters = new TokenValidationParameters
            {
                ValidateIssuer = true,
                ValidIssuer = $"https://login.microsoftonline.com/{tenant:D}/v2.0",
                ValidateAudience = true,
                ValidAudience = audience.ToString("D"),
                ValidateLifetime = true,
                ValidateIssuerSigningKey = true,
                RequireSignedTokens = true,
                RequireExpirationTime = true
            };
        });
        builder.Services.AddAuthorization(options => options.AddPolicy("ScannerCaller", policy =>
        {
            policy.RequireAuthenticatedUser();
            policy.RequireAssertion(context => GatewayAccessPolicy.IsAllowed(context.User, tenant, callers));
        }));
        builder.Services.AddSingleton(new SemaphoreSlim(concurrency, concurrency));
        builder.Services.AddSingleton(new GatewayLimits(signatureAgeHours, scanTimeoutSeconds, clamdPort));
    }

    public static void MapRoutes(WebApplication app)
    {
        app.UseAuthentication();
        app.UseAuthorization();

        // This is an internal-only ACA service. Ingress must terminate TLS and the
        // clamd sidecar must listen on localhost, never on any public endpoint.
        app.MapGet("/health", () => Results.Ok()).AllowAnonymous();
        app.MapPost("/v1/scan", async (HttpContext context, SemaphoreSlim slots, GatewayLimits limits, CancellationToken token) =>
        {
            if (context.Request.ContentLength is not long length || length <= 0 || length > ScanLimits.MaximumInputBytes ||
                !string.Equals(context.Request.ContentType, "application/octet-stream", StringComparison.OrdinalIgnoreCase))
                return Results.StatusCode(StatusCodes.Status400BadRequest);
            if (!await slots.WaitAsync(0, token))
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);

            try
            {
                using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
                budget.CancelAfter(TimeSpan.FromSeconds(limits.TimeoutSeconds));
                var content = new byte[(int)length];
                try
                {
                    await context.Request.Body.ReadExactlyAsync(content, budget.Token);
                    var remaining = new byte[1];
                    if (await context.Request.Body.ReadAsync(remaining, budget.Token) != 0)
                        return Results.StatusCode(StatusCodes.Status400BadRequest);

                    if (!await ClamdTransport.HasFreshSignaturesAsync("127.0.0.1", limits.ClamdPort,
                            TimeSpan.FromSeconds(5), TimeSpan.FromHours(limits.SignatureAgeHours),
                            TimeProvider.System.GetUtcNow(), budget.Token))
                        return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);

                    var verdict = await ClamdTransport.ScanAsync(content, "127.0.0.1", limits.ClamdPort,
                        TimeSpan.FromSeconds(limits.TimeoutSeconds), budget.Token);
                    return verdict switch
                    {
                        ScanVerdict.Clean => Results.NoContent(),
                        ScanVerdict.Unsafe => Results.StatusCode(StatusCodes.Status422UnprocessableEntity),
                        _ => Results.StatusCode(StatusCodes.Status503ServiceUnavailable)
                    };
                }
                finally
                {
                    // No content is persisted. Clear the temporary managed buffer when finished.
                    Array.Clear(content);
                }
            }
            catch (OperationCanceledException) when (!token.IsCancellationRequested)
            {
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            }
            catch (IOException)
            {
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            }
            finally
            {
                slots.Release();
            }
        }).RequireAuthorization("ScannerCaller");
    }
}
