using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.Http;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Http.Resilience;
using Microsoft.Extensions.Options;
using Polly;
using Polly.CircuitBreaker;
using Polly.Extensions.Http;
using Polly.Retry;
using Aonik.Application.Abstractions;
using Aonik.Platform.Contracts.Services.Authentication;
using Aonik.Platform.Contracts.Services.Messaging;
using Aonik.SharedKernel.Abstractions.Multitenancy;
using Aonik.Platform.Contracts.Services.Notifications;
using Aonik.Platform.Contracts.Services.Operations;
using Aonik.SharedKernel.Abstractions.Observability;
using Aonik.Application.Abstractions.Persistence;
using Aonik.Platform.Contracts.Services.ReferenceData;
using Aonik.Platform.Contracts.Services.Settings;
using Aonik.SharedKernel.Abstractions.Settings;
using Aonik.Application.Abstractions.Storage;
using Aonik.Application.Options;
using Aonik.Platform.Contracts.Services.Observability;
using Aonik.Platform.Contracts.Services.Storage;
using Aonik.SharedKernel.Abstractions.Storage;
using Aonik.Platform.Services.Onboarding;

using Aonik.Platform.Services.Identity;
using Aonik.Platform.Services.Registration;
using Aonik.Platform.Contracts.Services.Identity;

using Aonik.Platform.Services.Notifications;
using Aonik.Platform.Contracts.Services.Registration;
using Aonik.Platform.Contracts.Services.Onboarding;
using Aonik.SharedKernel.Abstractions;

using Aonik.Platform.Contracts.Models.Configuration;
using Aonik.Ai.Contracts.Services;
using Aonik.Infrastructure.Authentication;
using Aonik.Infrastructure.Ai.ModelCatalog;
using Aonik.Infrastructure.Authentication.Account;
using Aonik.Infrastructure.Authentication.Configuration;
using Aonik.Infrastructure.Authentication.PasswordReset;
using Aonik.Infrastructure.Authentication.Provisioning;
using Aonik.Infrastructure.Authentication.TokenExchange;

using Aonik.Infrastructure.Authorization;
using Aonik.Infrastructure.Communication;
using Aonik.Infrastructure.Communication.Configuration;
using Aonik.Infrastructure.ExternalServices.Postcodes;
using FluentStorage.Blobs;

using Aonik.Infrastructure.Identity;
using Aonik.Infrastructure.Settings;
using Aonik.Infrastructure.ReferenceData;
using Aonik.Infrastructure.Multitenancy;
using Aonik.Infrastructure.Notifications;
using Aonik.Infrastructure.Observability;
using Aonik.Infrastructure.Operations;
using Aonik.Infrastructure.Persistence;
using Aonik.Infrastructure.Storage;
using Aonik.Infrastructure.BackgroundJobs;
using Aonik.Infrastructure.Caching;
using Aonik.Infrastructure.Time;
using Aonik.Infrastructure.Features;
using Aonik.SharedKernel.Caching;
using Microsoft.FeatureManagement;
using Aonik.Infrastructure.Integrations;
using ZiggyCreatures.Caching.Fusion;


namespace Aonik.Infrastructure;

public static class DependencyInjection
{
    public static IServiceCollection AddInfrastructure(
        this IServiceCollection services,
        IConfiguration configuration,
        IHostEnvironment environment)
    {
        // Core abstractions
        services.AddSingleton<IClock, SystemClock>();
        services.AddConnectorInfrastructure(configuration);
        services.AddScoped<Aonik.Publishing.Contracts.IPublishingObjectStore, Publishing.PrivatePublicationObjectStore>();
        services.AddScoped<Publishing.DockerPackageVerifier>();
        services.AddHttpClient("Publishing.Verifier", client => client.Timeout = Timeout.InfiniteTimeSpan)
            .RemoveAllLoggers()
            .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false });
        services.AddScoped(sp => new Publishing.SessionPackageVerifier(
            sp.GetRequiredService<IHttpClientFactory>().CreateClient("Publishing.Verifier"),
            new Azure.Identity.ManagedIdentityCredential(Azure.Identity.ManagedIdentityId.SystemAssigned)));
        services.AddScoped<Aonik.Publishing.Contracts.IPackageVerifier, Publishing.PackageVerifierRouter>();
        services.AddScoped<Aonik.Publishing.Contracts.IPublicationArtifactStore, Publishing.ImmutablePublicationArtifactStore>();
        services.AddScoped<Aonik.Publishing.Contracts.ILegacyCatalogueMirror, Publishing.GitHubLegacyCatalogueMirror>();
        services.AddHttpClient("Publishing.PublicReadback", client => client.Timeout = TimeSpan.FromSeconds(95))
            .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false });
        services.AddHttpClient("Publishing.GitHubMirror", client => client.Timeout = TimeSpan.FromSeconds(60))
            .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false });
        services.AddScoped<ICurrentUserContext, HttpContextCurrentUserContext>();
        services.AddScoped<ICurrentUserProvider, HttpContextCurrentUserProvider>();
        services.AddScoped<ICorrelationContext, HttpContextCorrelationContext>();
        services.AddSingleton<IJsonSerializer, SystemTextJsonSerializer>();
        services.Configure<PlatformAdminOptions>(configuration.GetSection("PlatformAdmin"));
        services.Configure<CommunicationOptions>(configuration.GetSection("Communication"));
        services.Configure<FcmOptions>(configuration.GetSection("Notifications:Fcm"));
        services.Configure<ContainerAppsRuntimeOptions>(configuration.GetSection("Runtime:AzureContainerApps"));
        services.Configure<BlobStorageOptions>(configuration.GetSection("BlobStorage"));
        services.AddMemoryCache();
        services.AddFusionCache();

        // Plaid webhook signature verification (H13). Bound to the same config section as the
        // Plaid account-link gateway so it shares credentials + environment; the key provider
        // gets its own HttpClient pointed at the Plaid base URL.
        services.Configure<ExternalServices.Plaid.PlaidWebhookVerificationOptions>(
            configuration.GetSection("Finance:PersonalFinance:Plaid"));
        services.AddHttpClient<ExternalServices.Plaid.IPlaidWebhookKeyProvider, ExternalServices.Plaid.PlaidWebhookKeyProvider>(
            (sp, client) =>
            {
                var options = sp.GetRequiredService<IOptions<ExternalServices.Plaid.PlaidWebhookVerificationOptions>>().Value;
                if (Uri.TryCreate(options.BaseUrl, UriKind.Absolute, out var baseUri))
                {
                    client.BaseAddress = baseUri;
                }
            });
        services.AddScoped<ExternalServices.Plaid.IPlaidWebhookVerifier, ExternalServices.Plaid.PlaidWebhookVerifier>();

        services.AddSingleton<CachePolicyProvider>();
        services.AddSingleton<CacheSetRegistry>();
        services.AddSingleton<ICacheInvalidationPublisher, CacheInvalidationPublisher>();
        services.AddSingleton<FusionCacheInvalidationHandler>();
        services.AddHostedService<CacheInvalidationSubscriptionService>();
        services.AddScoped<ICacheStore, FusionCacheStore>();
        services.AddScoped<ICacheManagementService, CacheManagementService>();

        services.AddFeatureManagement()
            .AddFeatureFilter<TenantFeatureFilter>();

        services.AddScoped<IFeatureManager, DatabaseFeatureManager>();

        // Blob Storage factory (shared provider, content-type aware)
        services.AddSingleton<IBlobStorageFactory, BlobStorageFactoryService>();

        // Image Processing Service
        services.AddScoped<IImageProcessingService, ImageProcessingService>();

        // Profile Photo Store abstraction
        services.AddScoped<IProfilePhotoStore, ProfilePhotoStore>();
        
        services.AddScoped<Aonik.SharedKernel.Abstractions.Documents.IDocumentFileStore, DocumentFileStore>();
        services.AddScoped<Aonik.SharedKernel.Abstractions.Documents.IDocumentSafetyScanner, Aonik.Infrastructure.Documents.DocumentSafetyScanner>();

        // Generic file store for attachments (transaction receipts, etc.)
        services.AddScoped<Aonik.SharedKernel.Abstractions.Storage.IFileStore>(sp =>
        {
            var blobStorageFactory = sp.GetRequiredService<Aonik.Application.Abstractions.Storage.IBlobStorageFactory>();
            var storageOptions = sp.GetRequiredService<IOptions<BlobStorageOptions>>();
            return new FileStore(blobStorageFactory, storageOptions, storageOptions.Value.Attachments);
        });

        services.AddKeyedScoped<Aonik.SharedKernel.Abstractions.Storage.IFileStore>(FileStoreKeys.ProductImages, (sp, _) =>
        {
            var factory = sp.GetRequiredService<IBlobStorageFactory>();
            var options = sp.GetRequiredService<IOptions<BlobStorageOptions>>();
            return new FileStore(factory, options, options.Value.ProductImages);
        });

        services.AddHostedService<ProfilePhotoStorageInitializer>();

        services.Configure<ClamAvOptions>(configuration.GetSection(ClamAvOptions.SectionName));
        services.AddHttpClient<Aonik.Scanning.RemoteScanClient>(client => client.Timeout = Timeout.InfiniteTimeSpan)
            .ConfigurePrimaryHttpMessageHandler(Aonik.Scanning.RemoteScanClient.CreatePrivateHandler);
        services.AddSingleton<ClamAvScanner>();
        services.AddSingleton<Aonik.Platform.Contracts.Services.ContactEnquiries.IContactImageProcessor, ContactImageProcessor>();
        services.AddKeyedScoped<IFileStore>(FileStoreKeys.ContactImages, (sp, _) =>
            new ContactImageFileStore(sp.GetRequiredService<IBlobStorageFactory>(),
                sp.GetRequiredService<IOptions<BlobStorageOptions>>(), environment));

        // Multitenancy

        services.AddHttpContextAccessor();
        services.AddScoped<ITenantContext, TenantContext>();
        services.AddScoped<ITenantProvider, HttpContextTenantProvider>();

        // Database configuration
        // Testing environment uses InMemory database (configured in test projects)
        // All other environments use SQL Server
        if (environment.IsEnvironment("Testing"))
        {
            // InMemory database will be configured in test infrastructure (CustomWebApplicationFactory)
            // This is a no-op branch to allow tests to override DbContext
        }
        else
        {
            var connectionString = configuration.GetConnectionString("DefaultConnection")
                ?? configuration.GetConnectionString("AonikDb");

            if (string.IsNullOrWhiteSpace(connectionString))
            {
                if (environment.IsDevelopment())
                {
                    connectionString = "Server=(localdb)\\MSSQLLocalDB;Database=AonikDb;Trusted_Connection=True;TrustServerCertificate=True;";
                }
                else
                {
                    throw new InvalidOperationException("ConnectionStrings:DefaultConnection or ConnectionStrings:AonikDb is required for SQL Server.");
                }
            }

            services.AddDbContext<AonikDbContext>((sp, options) =>
            {
                options.UseSqlServer(connectionString, sqlServerOptions =>
                    sqlServerOptions.EnableRetryOnFailure());
            });
        }

        services.AddDataProtection()
            .SetApplicationName("Aonik")
            .PersistKeysToDbContext<AonikDbContext>();

        // Spec 090 — Ed25519 lives here because the BCL has none and the module must not take the
        // package dependency itself; the key protector rides the same DataProtection root as settings.
        services.AddSingleton<Aonik.SharedKernel.Abstractions.Entitlements.IEd25519Signer, Entitlements.BouncyCastleEd25519Signer>();
        services.AddSingleton<Aonik.SharedKernel.Abstractions.Entitlements.IEntitlementKeyProtector, Entitlements.EntitlementKeyProtector>();

        services.AddScoped<IAonikDbContext>(sp => sp.GetRequiredService<AonikDbContext>());

        // Infrastructure Services (implementations that wrap external systems)
        services.AddScoped<ISettingValueProtector, SettingValueProtector>();
        services.AddScoped<ISettingProvider, SettingService>();
        services.AddScoped<ISettingManager, SettingService>();
        services.AddScoped<ITenantSettingStore, SettingService>();
        services.AddScoped<Aonik.Finance.Contracts.Services.Payments.IStripeWebhookVerifier, ExternalServices.Stripe.StripeWebhookVerifier>();
#pragma warning disable EXTEXP0001 // Durable payment retries are explicit; a provider call makes one bounded attempt.
        services.AddHttpClient<Aonik.Finance.Contracts.Services.Payments.IPaymentProviderGateway, ExternalServices.Stripe.StripeCheckoutGateway>(client =>
        {
            client.Timeout = ExternalServices.Stripe.StripeCheckoutGateway.RequestTimeout;
            client.MaxResponseContentBufferSize = ExternalServices.Stripe.StripeCheckoutGateway.MaxResponseBytes;
        })
        .RemoveAllResilienceHandlers()
        .RemoveAllLoggers()
        .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
#pragma warning restore EXTEXP0001
        services.AddScoped<IReferenceDataService, ReferenceDataService>();
        services.Configure<PostcodesIoOptions>(configuration.GetSection(PostcodesIoOptions.SectionName));
#pragma warning disable EXTEXP0001 // The official holiday preview is one bounded read, never a checkout dependency.
        services.AddHttpClient<Aonik.Commerce.Services.Fulfilment.IBankHolidaySource, ExternalServices.Fulfilment.GovUkBankHolidaySource>(client =>
        {
            client.Timeout = ExternalServices.Fulfilment.GovUkBankHolidaySource.RequestTimeout;
            client.MaxResponseContentBufferSize = ExternalServices.Fulfilment.GovUkBankHolidaySource.MaxResponseBytes;
        })
        .RemoveAllResilienceHandlers()
        .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
#pragma warning restore EXTEXP0001
#pragma warning disable EXTEXP0001 // This lookup makes one attempt within HttpClient's timeout, without inherited retries.
        services.AddHttpClient<Aonik.Commerce.Services.Fulfilment.IPostcodeLookup, PostcodesIoLookup>(client =>
        {
            client.Timeout = PostcodesIoLookup.RequestTimeout;
            client.MaxResponseContentBufferSize = PostcodesIoLookup.MaxResponseBytes;
        })
        .RemoveAllResilienceHandlers()
        .RemoveAllLoggers() // The lookup path contains the customer's postcode.
        .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
#pragma warning restore EXTEXP0001
        services.AddHttpClient<IAiModelCatalogSource, ModelsDevAiModelCatalogSource>((_, client) =>
        {
            client.BaseAddress = new Uri(configuration["AI:ModelCatalog:BaseAddress"] ?? "https://models.dev", UriKind.Absolute);
            client.Timeout = TimeSpan.FromSeconds(configuration.GetValue<int?>("AI:ModelCatalog:TimeoutSeconds") ?? 30);
        });
        // Spec 096 / aonik#323 — the one supported classification route, and the preserved-input store
        // the gate refuses to run without. The route is always registered; its key is the tenant's
        // Ai.OpenAI.ApiKey from the Settings module, read at the moment of each call, so an operator
        // sets or rotates it from the Admin UI and no deployment carries it. A tenant with no key is a
        // check the gate records as unavailable — nothing passes through.
        services.AddScoped<Aonik.Ai.Services.Safety.IPreservedInputStore, Aonik.Ai.Services.Safety.FilePreservedInputStore>();
        services.AddHttpClient<Ai.Safety.OpenAIModerationProvider>(client => client.Timeout = TimeSpan.FromSeconds(30));
        services.AddScoped<Aonik.Ai.Services.Safety.ISafetyClassificationProvider>(sp => sp.GetRequiredService<Ai.Safety.OpenAIModerationProvider>());

        services.AddHttpClient<Auth0UserProvisioner>();
        services.AddHttpClient<AzureAdUserProvisioner>();
        // Spec 026 Part 2 — IdP management clients used by the hard-
        // delete pipeline. Same HTTP client lifecycle as the existing
        // provisioners; the underlying API endpoint differs (delete vs
        // create) but the token-acquisition flow is identical.
        services.AddHttpClient<Auth0ManagementClient>();
        services.AddHttpClient<AzureAdManagementClient>();
        services.AddHttpClient<Auth0AuthTokenService>();
        services.AddHttpClient<AzureAdAuthTokenService>();
#pragma warning disable EXTEXP0001 // Identity delivery and confirmed changes make one bounded attempt; durable actions own retries.
        services.AddHttpClient<Auth0PasswordResetService>(client =>
        {
            client.Timeout = TimeSpan.FromSeconds(10);
            client.MaxResponseContentBufferSize = 64 * 1024;
        }).RemoveAllLoggers().RemoveAllResilienceHandlers()
            .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
        services.AddHttpClient<AzureAdB2cPasswordResetService>();
        services.AddHttpClient<Auth0AccountService>(client =>
        {
            client.Timeout = TimeSpan.FromSeconds(10);
            client.MaxResponseContentBufferSize = 64 * 1024;
        }).RemoveAllLoggers().RemoveAllResilienceHandlers()
            .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
        services.AddHttpClient<AzureAdAccountService>();
#pragma warning restore EXTEXP0001
        // Spec 029 — Keycloak occupies the same shape as Auth0/AzureAd. Five
        // typed HttpClients backing the five capability surfaces, registered
        // here so the factories above can be constructed with all three
        // provider instances. Operator selects between them at runtime via
        // the Auth.Provider setting; the factories dispatch by string match.
        services.AddHttpClient<KeycloakUserProvisioner>();
        services.AddHttpClient<KeycloakManagementClient>();
        services.AddHttpClient<KeycloakAuthTokenService>();
        services.AddHttpClient<KeycloakPasswordResetService>();
        services.AddHttpClient<KeycloakAccountService>();
        services.AddScoped<IIdpUserProvisionerFactory, IdpUserProvisionerFactory>();
        services.AddScoped<IIdentityProviderManagementClientFactory, IdentityProviderManagementClientFactory>();
        services.AddScoped<IAuthTokenServiceFactory, AuthTokenServiceFactory>();
        services.AddScoped<IIdpPasswordResetServiceFactory, IdpPasswordResetServiceFactory>();
        services.AddScoped<IIdpAccountServiceFactory, IdpAccountServiceFactory>();
        services.AddScoped<IEmailSender, AzureCommunicationEmailSender>();
        services.AddSingleton<Aonik.Finance.Contracts.Services.Remittance.IRemittanceReceiptRenderer, Aonik.Infrastructure.Receipts.RemittanceReceiptRenderer>();
        services.AddScoped<ISmsSender, AzureCommunicationSmsSender>();
        services.AddSingleton<INotificationTemplateRenderer, FluidNotificationTemplateRenderer>();
        services.AddHttpClient<IPushNotificationSender, FirebasePushNotificationSender>();



        // Application Insights observability queries
#pragma warning disable EXTEXP0001 // RemoveAllResilienceHandlers is the supported way to replace the inherited default handler for this named client.
        services.AddHttpClient("AppInsights", client =>
        {
            client.BaseAddress = new Uri("https://api.applicationinsights.io/v1/apps/");
            client.Timeout = TimeSpan.FromSeconds(30);
        })
        .RemoveAllResilienceHandlers()
        .AddStandardResilienceHandler(options =>
        {
            // App Insights KQL queries can legitimately take longer than the
            // 10s default per-attempt timeout used by the shared standard
            // resilience pipeline. Keep retries/circuit breaking, but widen
            // the overall budget to match the client timeout configured above
            // without violating the standard circuit-breaker validation rules.
            options.TotalRequestTimeout.Timeout = TimeSpan.FromSeconds(30);
            options.AttemptTimeout.Timeout = TimeSpan.FromSeconds(15);
        });
#pragma warning restore EXTEXP0001
        services.AddHttpClient("AzureResourceManager", client =>
        {
            client.BaseAddress = new Uri(configuration["Runtime:AzureContainerApps:ManagementBaseUrl"] ?? "https://management.azure.com/");
            client.Timeout = TimeSpan.FromSeconds(30);
        });
        services.AddScoped<IObservabilityService, Observability.AppInsightsQueryService>();
        services.AddScoped<IRuntimeOperationsService, ContainerAppsRuntimeService>();

        // Background jobs core services. Quartz runtime registration is owned by execution hosts.
        services.AddAonikBackgroundJobCoreServices();

        // Vector Store (Qdrant) for RAG capabilities
        services.Configure<Aonik.Infrastructure.VectorStore.Qdrant.QdrantConfiguration>(
            configuration.GetSection("Qdrant"));

        // HTTP client for Qdrant.
        //
        // ServiceDefaults.ConfigureHttpClientDefaults attaches the
        // Microsoft.Extensions.Http.Resilience StandardResilienceHandler
        // to every HttpClient by default — for Qdrant that means each
        // failed call retries up to 3 times with a 10 s AttemptTimeout
        // each. When dev Qdrant is slow / restarting, a single
        // /readyz call becomes ~30 s of blocking work and emits ~3
        // SocketException + 3 TaskCanceledException entries at Error
        // severity (the bulk of the platform's "incidents" panel —
        // 75+ events per restart). Override the standard handler with
        // a tighter, Qdrant-specific config so a slow Qdrant is loud
        // exactly once, not three times, and recovers in seconds
        // rather than tens of seconds.
        services.AddHttpClient<Aonik.Infrastructure.VectorStore.Qdrant.QdrantHttpClient>((sp, client) =>
        {
            var config = sp.GetRequiredService<IOptions<Aonik.Infrastructure.VectorStore.Qdrant.QdrantConfiguration>>().Value;
            client.BaseAddress = new Uri(config.Endpoint);
            client.DefaultRequestHeaders.Add("api-key", config.ApiKey);
            client.Timeout = TimeSpan.FromSeconds(config.Timeout);
        })
        .AddStandardResilienceHandler(options =>
        {
            // 15 s per attempt comfortably covers an ACA Consumption-plan
            // Qdrant cold start (image pull + Azure Files mount + Qdrant
            // boot to /readyz typically lands around 10–15 s). Previously
            // 3 s, which fired before Qdrant came up in dev (Qdrant has
            // minReplicas=0 there) and produced ~110 OnTimeout Error logs
            // per day across api + worker as health probes hit a sleeping
            // instance. The HttpClient.Timeout (config-driven, default
            // 30 s) remains the absolute upper bound for the WHOLE request.
            options.AttemptTimeout.Timeout = TimeSpan.FromSeconds(15);
            options.TotalRequestTimeout.Timeout = TimeSpan.FromSeconds(30);
            // QdrantCollectionInitializer already runs its own
            // 3-attempt loop with a 2 s delay between attempts; one
            // additional retry inside Polly is enough belt-and-braces
            // for transient packet loss without compounding the noise.
            options.Retry.MaxRetryAttempts = 1;
        });

        // Vector store and embedding services
        services.AddScoped<Aonik.Infrastructure.VectorStore.Contracts.IVectorStore,
            Aonik.Infrastructure.VectorStore.Qdrant.QdrantVectorStore>();
        services.AddScoped<Aonik.Infrastructure.VectorStore.Contracts.IEmbeddingService,
            Aonik.Infrastructure.VectorStore.Providers.OpenAiEmbeddingService>();

        // Party-scoped document RAG index (Spec 035 §14). Layers owner_party_id /
        // classification / purpose scoping on top of the vector store's fail-closed
        // tenant isolation, and supplies the scroll-then-delete purge for erasure.
        services.AddScoped<Aonik.Infrastructure.VectorStore.ScopedDocumentVectorIndex>();
        services.AddScoped<Aonik.SharedKernel.Abstractions.Documents.IDocumentSearch>(
            sp => sp.GetRequiredService<Aonik.Infrastructure.VectorStore.ScopedDocumentVectorIndex>());
        services.AddScoped<Aonik.SharedKernel.Abstractions.Documents.IDocumentVectorIndex>(
            sp => sp.GetRequiredService<Aonik.Infrastructure.VectorStore.ScopedDocumentVectorIndex>());

        // Native text/DOCX reuse the current extractor. Local OCR/PDF parsing is explicitly enabled by the host.
        services.AddScoped<Aonik.SharedKernel.Abstractions.Documents.IDocumentTextExtractor,
            Aonik.Infrastructure.Documents.DocumentTextExtractor>();
        services.Configure<Aonik.Infrastructure.Documents.DocumentOcrOptions>(configuration.GetSection(Aonik.Infrastructure.Documents.DocumentOcrOptions.SectionName));
        services.TryAddSingleton<Aonik.SharedKernel.Abstractions.Documents.IDocumentOcrExtractor,
            Aonik.Infrastructure.Documents.ProcessDocumentOcrExtractor>();

        // Collection initializer
        services.AddHostedService<Aonik.Infrastructure.VectorStore.Qdrant.QdrantCollectionInitializer>();

        // OpenTelemetry metrics for vector store
        services.AddSingleton<Aonik.Infrastructure.VectorStore.QdrantMetrics>();

        // User memory backend selection. The Ai.UserMemory.Backend setting
        // is global (not tenant- or user-scoped) and operationally only
        // changes via a process restart, so we resolve it ONCE at startup
        // (see InitializeUserMemoryBackendAsync) and cache the choice on a
        // singleton. The per-request factory below is then sync-only and
        // does not block a thread-pool thread on a DB lookup, which is
        // what the previous .GetAwaiter().GetResult() did per scoped
        // resolution.
        services.AddSingleton<Aonik.Infrastructure.VectorStore.UserMemoryBackendSelection>();
        services.AddScoped<Aonik.Infrastructure.VectorStore.QdrantUserMemoryService>();
        services.AddScoped<Aonik.Ai.Contracts.Services.IUserMemoryService>(sp =>
        {
            var selection = sp.GetRequiredService<Aonik.Infrastructure.VectorStore.UserMemoryBackendSelection>();
            return selection.IsQdrant
                ? sp.GetRequiredService<Aonik.Infrastructure.VectorStore.QdrantUserMemoryService>()
                : sp.GetRequiredService<Aonik.Ai.Services.UserMemoryService>();
        });

        // AI provider settings — resolves from Settings module with IConfiguration fallback.
        // Registered here (not in AiModule) because the implementation needs ISettingProvider
        // from Aonik.Platform, which Aonik.Ai does not reference. Tenant first: the tenant is the
        // product, and its operator configures the provider and key it runs on.
        services.AddScoped<Aonik.Infrastructure.Settings.TenantFirstSettingReader>();
        services.AddScoped<Aonik.SharedKernel.Abstractions.Ai.IAiProviderSettings,
            Aonik.Infrastructure.Settings.AiProviderSettings>();

        // Domain readiness probes for the two external systems on the
        // request path. Both are tagged "ready" so they show up at
        // /health (the readiness probe) but not /alive — a SQL or
        // Qdrant outage takes the pod out of rotation, it does not
        // recycle the running process. ServiceDefaults' base "self"
        // check stays the only "live" entry.
        services.AddHealthChecks()
            .AddCheck<Aonik.Infrastructure.Health.SqlServerHealthCheck>(
                name: "sql-server",
                failureStatus: Microsoft.Extensions.Diagnostics.HealthChecks.HealthStatus.Unhealthy,
                tags: ["ready", "db", "sql"],
                timeout: TimeSpan.FromSeconds(5))
            .AddCheck<Aonik.Infrastructure.Health.QdrantHealthCheck>(
                name: "qdrant",
                failureStatus: Microsoft.Extensions.Diagnostics.HealthChecks.HealthStatus.Degraded,
                tags: ["ready", "vector-store", "qdrant"],
                timeout: TimeSpan.FromSeconds(5));

        return services;
    }

    public static IServiceCollection AddAonikAuthenticationAndAuthorization(
        this IServiceCollection services,
        IConfiguration configuration)
    {
        // Register authentication services
        services.AddScoped<ITenantResolver, TenantResolver>();

        // Add authentication
        services.AddAonikAuthentication(configuration);

        // Add authorization
        services.AddAuthorization(options =>
        {
            // Role-based policies (API boundary)
            options.AddPolicy("PlatformAdmin", policy =>
            {
                policy.RequireAuthenticatedUser();
                policy.Requirements.Add(new PlatformAdminRequirement());
            });

            options.AddPolicy("AdminPolicy", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["PlatformAdmin", "TenantAdmin"],
                    Array.Empty<string>())));

            options.AddPolicy("UserPolicy", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["PersonalUser", "Operations", "ReadOnly"],
                    Array.Empty<string>())));

            options.AddPolicy("PublishingReviewPolicy", policy =>
            {
                policy.RequireAuthenticatedUser();
                policy.Requirements.Add(new PermissionRequirement("Publishing.Review"));
            });
            options.AddPolicy("PublishingManagementPolicy", policy =>
            { policy.RequireAuthenticatedUser(); policy.Requirements.Add(new RoleOrPermissionRequirement(Array.Empty<string>(), ["Publishing.Review", "Publishing.Publish", "Publishing.Withdraw"])); });
            options.AddPolicy("PublishingPublishPolicy", policy =>
            { policy.RequireAuthenticatedUser(); policy.Requirements.Add(new PermissionRequirement("Publishing.Publish")); });
            options.AddPolicy("PublishingWithdrawPolicy", policy =>
            { policy.RequireAuthenticatedUser(); policy.Requirements.Add(new PermissionRequirement("Publishing.Withdraw")); });

            // Composite (AdminPolicy OR UserPolicy)
            options.AddPolicy("AdminUserPolicy", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["PlatformAdmin", "TenantAdmin", "PersonalUser", "Operations", "ReadOnly"],
                    Array.Empty<string>())));

            // Staff reads that expose tenant-wide customer information must exclude PersonalUser.
            options.AddPolicy("AdminReadPolicy", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["PlatformAdmin", "TenantAdmin", "Operations", "ReadOnly"],
                    Array.Empty<string>())));

            // Write variant of AdminUserPolicy: the same role set MINUS the read-only
            // role. RoleOrPermissionAuthorizationHandler succeeds on any role match, so
            // a principal named ReadOnly would otherwise satisfy AdminUserPolicy and reach
            // state-changing finance endpoints (H12 privilege-escalation gap). Mutating
            // endpoints reference this policy; read/compute-only endpoints stay on
            // AdminUserPolicy so ReadOnly keeps its read access. PersonalUser is retained
            // here because Payabo (B2C) self-service legitimately mutates its own orders.
            options.AddPolicy("AdminUserWritePolicy", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["PlatformAdmin", "TenantAdmin", "PersonalUser", "Operations"],
                    Array.Empty<string>())));

            // Admin-only write policy: staff roles that operate the platform, MINUS the
            // self-service B2C role (PersonalUser) and the read-only role (ReadOnly). Use this
            // for platform-configuration mutations — agent/workflow config, AI model/provider/
            // task/prompt/route-policy management — that a Payabo end user or a read-only
            // operator must never perform (H12). It is deliberately broader than AdminPolicy
            // (which is PlatformAdmin/TenantAdmin only) because Operations legitimately runs
            // this configuration, but narrower than AdminUserWritePolicy, which still admits
            // PersonalUser for self-service writes.
            options.AddPolicy("AdminWritePolicy", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["PlatformAdmin", "TenantAdmin", "Operations"],
                    Array.Empty<string>())));

            // Mobile voice policy — Payabo end users + admin smoke testers. Originally
            // PersonalUser-only (spec 022 Phase 1); spec 024 Phase E* added an in-admin "Live
            // voice test" card on the Voice Mode tab that needs admin tokens to connect. The
            // alternative (a separate admin-only WSS endpoint) would duplicate the entire
            // pipeline factory + agent resolution; sharing the endpoint and widening the
            // policy is the lean cut. PlatformAdmin / TenantAdmin already see every voice
            // setting in the admin UI, so granting them connection rights here is consistent.
            options.AddPolicy("MobileVoicePolicy", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["PersonalUser", "PlatformAdmin", "TenantAdmin"],
                    Array.Empty<string>())));

            // Back-compat aliases (prefer *Policy names)
            options.AddPolicy("AdminUser", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["PlatformAdmin", "TenantAdmin", "PersonalUser", "Operations", "ReadOnly"],
                    Array.Empty<string>())));

            options.AddPolicy("Admin", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["PlatformAdmin", "TenantAdmin"],
                    Array.Empty<string>())));

            options.AddPolicy("TenantAdmin", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["TenantAdmin"],
                    Array.Empty<string>())));

            options.AddPolicy("Operations", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["Operations"],
                    Array.Empty<string>())));

            options.AddPolicy("TenantAdminOrOperations", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["TenantAdmin", "Operations"],
                    Array.Empty<string>())));

            options.AddPolicy("OperationsOrReadOnly", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["Operations", "ReadOnly"],
                    Array.Empty<string>())));

            options.AddPolicy("ReadOnly", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["ReadOnly"],
                    Array.Empty<string>())));

            options.AddPolicy("Compliance", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["Compliance"],
                    Array.Empty<string>())));

            options.AddPolicy("PersonalUser", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["PersonalUser"],
                    Array.Empty<string>())));

            options.AddPolicy("PlatformUser", policy =>
                policy.Requirements.Add(new RoleOrPermissionRequirement(
                    ["PersonalUser", "Operations", "ReadOnly"],
                    Array.Empty<string>())));
        });

        // Register authorization handlers (SCOPED for permission handler)
        services.AddScoped<IAuthorizationHandler, PermissionAuthorizationHandler>();
        services.AddSingleton<IAuthorizationHandler, PlatformAdminHandler>();
        services.AddScoped<IAuthorizationHandler, RoleOrPermissionAuthorizationHandler>();

        // Register dynamic policy provider
        services.AddSingleton<IAuthorizationPolicyProvider, PermissionPolicyProvider>();

        return services;
    }
}
