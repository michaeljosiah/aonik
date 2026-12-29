using System.Net;
using System.Text;
using System.Text.Json;

using Aonik.PersonalFinance.Contracts.Services;
using Aonik.PersonalFinance.Services;
using FluentAssertions;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;

namespace Aonik.Application.Tests.PersonalFinance;

public class PlaidAccountLinkProviderGatewayTests
{
    private sealed class RecordingHttpMessageHandler : HttpMessageHandler
    {
        private readonly Queue<HttpResponseMessage> _responses = new();

        public HttpRequestMessage? LastRequest { get; private set; }

        public string? LastRequestBody { get; private set; }

        public void EnqueueJsonResponse(object payload, HttpStatusCode statusCode = HttpStatusCode.OK)
        {
            _responses.Enqueue(new HttpResponseMessage(statusCode)
            {
                Content = new StringContent(
                    JsonSerializer.Serialize(payload),
                    Encoding.UTF8,
                    "application/json")
            });
        }

        protected override async Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            LastRequest = request;
            LastRequestBody = request.Content == null
                ? null
                : await request.Content.ReadAsStringAsync(cancellationToken);

            if (_responses.Count == 0)
            {
                throw new InvalidOperationException("No fake HTTP response was queued.");
            }

            return _responses.Dequeue();
        }
    }

    private static PlaidAccountLinkProviderGateway CreateGateway(RecordingHttpMessageHandler handler)
    {
        var httpClient = new HttpClient(handler)
        {
            BaseAddress = new Uri("https://sandbox.plaid.com/")
        };

        var options = Microsoft.Extensions.Options.Options.Create(new PlaidAccountLinkOptions
        {
            UseRealPlaidApi = true,
            BaseUrl = "https://sandbox.plaid.com",
            ClientId = "plaid-client-id",
            Secret = "plaid-secret",
            ClientName = "Payabo",
            Language = "en",
            Products = ["transactions"],
            CountryCodes = ["US"]
        });

        var dataProtectionProvider = DataProtectionProvider.Create("Aonik.PlaidTests");

        return new PlaidAccountLinkProviderGateway(
            httpClient,
            options,
            dataProtectionProvider,
            NullLogger<PlaidAccountLinkProviderGateway>.Instance);
    }

    private static string ProtectAccessToken(string value)
    {
        var provider = DataProtectionProvider.Create("Aonik.PlaidTests");
        var protector = provider.CreateProtector("Aonik.Finance.PlaidAccountLinks");
        return $"protected:{protector.Protect(value)}";
    }

    [Fact]
    public async Task HostedLink_Should_ExchangeOnlyTheStoredSessionsResult()
    {
        var handler = new RecordingHttpMessageHandler();
        var gateway = CreateGateway(handler);
        handler.EnqueueJsonResponse(new
        {
            link_token = "link-sandbox-private",
            hosted_link_url = "https://secure.plaid.com/link/start",
            expiration = DateTime.UtcNow.AddMinutes(10)
        });
        var tenant = Guid.NewGuid();
        var user = Guid.NewGuid();
        var id = Guid.NewGuid();

        var session = await gateway.CreateSessionAsync(new AccountLinkProviderSessionRequest(
            tenant, user, id, null, null, null, "connect", null, null, "GB", "Payabo", null, HostedLink: true));

        session.HostedUrl.Should().Be("https://secure.plaid.com/link/start");
        handler.LastRequestBody.Should().Contain("\"hosted_link\":{}");
        var exchange = new AccountLinkProviderExchangeRequest(tenant, user, id, null, null,
            session.LaunchToken, "hosted-complete", "connect");
        var substituted = () => gateway.ExchangeSessionAsync(exchange with { TemporaryCode = "public-injected" });
        await substituted.Should().ThrowAsync<ArgumentException>();
        handler.EnqueueJsonResponse(new { link_sessions = Array.Empty<object>() });
        var pending = () => gateway.ExchangeSessionAsync(exchange);
        await pending.Should().ThrowAsync<InvalidOperationException>();
        handler.LastRequestBody.Should().Contain("\"link_token\":\"link-sandbox-private\"");
        handler.EnqueueJsonResponse(new
        {
            link_sessions = new[] { new { finished_at = DateTime.UtcNow,
                results = new { item_add_results = new[] { new { public_token = "public-sandbox-owner" } } } } }
        });
        handler.EnqueueJsonResponse(new { access_token = "access-private" });
        handler.EnqueueJsonResponse(new { item = new { item_id = "item-one" } });
        handler.EnqueueJsonResponse(new { accounts = Array.Empty<object>() });
        var result = await gateway.ExchangeSessionAsync(exchange);
        result.ProviderConnectionReference.Should().Be("item-one");
        result.SecretReference.Should().NotContain("access-private");
    }

    [Fact]
    public async Task HostedLink_Should_RequireSuccessfulHandoffBeforeReusingTheExistingItem()
    {
        var handler = new RecordingHttpMessageHandler();
        var gateway = CreateGateway(handler);
        var secret = ProtectAccessToken("access-existing");
        var request = new AccountLinkProviderSessionRequest(Guid.NewGuid(), Guid.NewGuid(), Guid.NewGuid(),
            Guid.NewGuid(), "item-one", secret, "update", null, null, "GB", "Payabo", null, HostedLink: true);
        handler.EnqueueJsonResponse(new
        {
            link_token = "link-sandbox-update", expiration = DateTime.UtcNow.AddMinutes(10),
            hosted_link_url = "https://secure.plaid.com/link/update"
        });
        var session = await gateway.CreateSessionAsync(request);
        handler.LastRequestBody.Should().NotContain("\"products\"");
        var exchange = new AccountLinkProviderExchangeRequest(request.TenantId, request.UserId, request.SessionId,
            request.ConnectionId, request.ExistingConnectionReference, session.LaunchToken, "hosted-complete",
            "update", secret);
        var events = new[] { new { event_name = "HANDOFF" } };
        handler.EnqueueJsonResponse(new
        {
            link_sessions = new[] { new { finished_at = DateTime.UtcNow, exit = new { }, events } }
        });
        var abandoned = () => gateway.ExchangeSessionAsync(exchange);
        await abandoned.Should().ThrowAsync<InvalidOperationException>();
        handler.EnqueueJsonResponse(new { link_sessions = new[] { new { finished_at = DateTime.UtcNow, events } } });
        handler.EnqueueJsonResponse(new { item = new { item_id = "item-one" } });
        handler.EnqueueJsonResponse(new { accounts = Array.Empty<object>() });

        var result = await gateway.ExchangeSessionAsync(exchange);

        result.ProviderConnectionReference.Should().Be("item-one");
        result.SecretReference.Should().NotContain("access-existing");
    }

    [Fact]
    public async Task SyncTransactionsAsync_Should_KeepPendingActivityOutOfPostedSpending()
    {
        var handler = new RecordingHttpMessageHandler();
        handler.EnqueueJsonResponse(new
        {
            added = new[] { new { transaction_id = "hold", account_id = "owner", pending = true } },
            modified = Array.Empty<object>(), removed = Array.Empty<object>(), next_cursor = "after", has_more = false
        });
        var gateway = CreateGateway(handler);

        var result = await gateway.SyncTransactionsAsync(new AccountLinkProviderTransactionsSyncRequest(
            Guid.NewGuid(), Guid.NewGuid(), Guid.NewGuid(), "item", ProtectAccessToken("access-test"), null));

        result.Transactions.Should().BeEmpty();
        result.RemovedTransactionReferences.Should().ContainSingle().Which.Should().Be("hold");
        result.NextCursor.Should().Be("after");
    }

    [Fact]
    public async Task CreateSessionAsync_Should_SendAndroidPackageName_WhenCreatingLinkToken()
    {
        // Arrange
        var handler = new RecordingHttpMessageHandler();
        handler.EnqueueJsonResponse(new
        {
            link_token = "link-sandbox-token",
            expiration = DateTime.UtcNow.AddMinutes(30),
            request_id = "req-link-token"
        });
        var gateway = CreateGateway(handler);

        // Act
        var result = await gateway.CreateSessionAsync(
            new AccountLinkProviderSessionRequest(
                Guid.NewGuid(),
                Guid.NewGuid(),
                Guid.NewGuid(),
                null,
                null,
                null,
                "connect",
                "com.payabo.mobile",
                null,
                "US",
                "Payabo Android",
                null));

        // Assert
        result.LaunchToken.Should().Be("link-sandbox-token");
        handler.LastRequest.Should().NotBeNull();
        handler.LastRequest!.RequestUri!.ToString().Should().EndWith("/link/token/create");
        handler.LastRequestBody.Should().Contain("\"android_package_name\":\"com.payabo.mobile\"");
        handler.LastRequestBody.Should().Contain("\"client_user_id\"");
    }

    [Fact]
    public async Task CreateSessionAsync_Should_OmitAndroidPackageName_WhenNotProvided()
    {
        // Arrange
        var handler = new RecordingHttpMessageHandler();
        handler.EnqueueJsonResponse(new
        {
            link_token = "link-sandbox-token-ios",
            expiration = DateTime.UtcNow.AddMinutes(30),
            request_id = "req-link-token-ios"
        });
        var gateway = CreateGateway(handler);

        // Act
        var result = await gateway.CreateSessionAsync(
            new AccountLinkProviderSessionRequest(
                Guid.NewGuid(),
                Guid.NewGuid(),
                Guid.NewGuid(),
                null,
                null,
                null,
                "connect",
                null, // No AndroidPackageName (iOS / web)
                null,
                "US",
                "Payabo iOS",
                null));

        // Assert
        result.LaunchToken.Should().Be("link-sandbox-token-ios");
        handler.LastRequest.Should().NotBeNull();
        handler.LastRequest!.RequestUri!.ToString().Should().EndWith("/link/token/create");
        handler.LastRequestBody.Should().NotContain("android_package_name");
        handler.LastRequestBody.Should().Contain("\"client_user_id\"");
    }

    [Fact]
    public async Task ExchangeSessionAsync_Should_RejectSimulatedToken_WhenUsingRealGateway()
    {
        // Arrange
        var handler = new RecordingHttpMessageHandler();
        var gateway = CreateGateway(handler);

        // Act
        var act = () => gateway.ExchangeSessionAsync(
            new AccountLinkProviderExchangeRequest(
                Guid.NewGuid(),
                Guid.NewGuid(),
                Guid.NewGuid(),
                null,
                null,
                "link-sandbox-token",
                "mobile-plaid-1234567890",
                "connect"));

        // Assert
        var ex = await act.Should().ThrowAsync<InvalidOperationException>();
        ex.WithMessage("*Invalid public token format*");
        ex.WithMessage("*UseRealPlaidApi*");
        ex.Which.Message.Should().NotContain("mobile-plaid-1234567890");
    }

    [Fact]
    public async Task ExchangeSessionAsync_Should_ProtectAccessTokenAndMapAccounts()
    {
        // Arrange
        var handler = new RecordingHttpMessageHandler();
        handler.EnqueueJsonResponse(new
        {
            access_token = "access-sandbox-token",
            item_id = "item-sandbox-123"
        });
        handler.EnqueueJsonResponse(new
        {
            item = new
            {
                item_id = "item-sandbox-123",
                institution_id = "ins_109508",
                consent_expiration_time = (DateTime?)null
            }
        });
        handler.EnqueueJsonResponse(new
        {
            accounts = new object[]
            {
                new
                {
                    account_id = "acc-checking-1",
                    name = "Primary Checking",
                    type = "depository",
                    subtype = "checking",
                    mask = "1842",
                    balances = new
                    {
                        iso_currency_code = "USD"
                    }
                },
                new
                {
                    account_id = "acc-savings-1",
                    name = "Rainy Day Savings",
                    type = "depository",
                    subtype = "savings",
                    mask = "8801",
                    balances = new
                    {
                        iso_currency_code = "USD"
                    }
                }
            }
        });
        handler.EnqueueJsonResponse(new
        {
            institution = new
            {
                institution_id = "ins_109508",
                name = "First Platypus Bank"
            }
        });

        var gateway = CreateGateway(handler);

        // Act
        var result = await gateway.ExchangeSessionAsync(
            new AccountLinkProviderExchangeRequest(
                Guid.NewGuid(),
                Guid.NewGuid(),
                Guid.NewGuid(),
                null,
                null,
                "link-sandbox-token",
                "public-sandbox-token",
                "connect"));

        // Assert
        result.ProviderConnectionReference.Should().Be("item-sandbox-123");
        result.SecretReference.Should().StartWith("protected:");
        result.InstitutionName.Should().Be("First Platypus Bank");
        result.Accounts.Should().HaveCount(2);
        result.Accounts[0].AccountType.Should().Be("bank");
        result.Accounts[0].AccountSubtype.Should().Be("current");
        result.Accounts[0].Last4.Should().Be("1842");
    }

    [Fact]
    public async Task SyncTransactionsAsync_Should_MapTransactionsAndRemovedReferences()
    {
        // Arrange
        var handler = new RecordingHttpMessageHandler();
        handler.EnqueueJsonResponse(new
        {
            added = new object[]
            {
                new
                {
                    transaction_id = "txn-001",
                    account_id = "acc-checking-1",
                    amount = 12.34m,
                    iso_currency_code = "USD",
                    merchant_name = "Blue Bottle",
                    name = "Morning coffee",
                    date = DateTime.UtcNow.Date,
                    authorized_date = DateTime.UtcNow.Date,
                    pending = false,
                    personal_finance_category = new
                    {
                        primary = "FOOD_AND_DRINK"
                    }
                }
            },
            modified = new object[] { },
            removed = new object[]
            {
                new
                {
                    transaction_id = "txn-removed-1"
                }
            },
            next_cursor = "cursor-123",
            has_more = false
        });

        var gateway = CreateGateway(handler);

        // Act
        var result = await gateway.SyncTransactionsAsync(
            new AccountLinkProviderTransactionsSyncRequest(
                Guid.NewGuid(),
                Guid.NewGuid(),
                Guid.NewGuid(),
                "item-sandbox-123",
                ProtectAccessToken("access-sandbox-token"),
                null));

        // Assert
        result.NextCursor.Should().Be("cursor-123");
        result.SyncStatus.Should().Be("TransactionsSyncComplete");
        result.Transactions.Should().HaveCount(1);
        result.Transactions[0].Amount.Should().Be(-12.34m);
        result.Transactions[0].Category.Should().Be("groceries");
        result.Transactions[0].SubCategory.Should().BeNull();
        result.RemovedTransactionReferences.Should().ContainSingle("txn-removed-1");
        handler.LastRequestBody.Should().Contain("\"access_token\"");
        handler.LastRequest!.RequestUri!.ToString().Should().EndWith("/transactions/sync");
    }

    [Fact]
    public async Task SyncTransactionsAsync_Should_ResolveSubCategory_WhenDetailedCategoryIsProvided()
    {
        // Arrange
        var handler = new RecordingHttpMessageHandler();
        handler.EnqueueJsonResponse(new
        {
            added = new object[]
            {
                new
                {
                    transaction_id = "txn-002",
                    account_id = "acc-checking-1",
                    amount = 55.00m,
                    iso_currency_code = "USD",
                    merchant_name = "Uber",
                    name = "Uber ride",
                    date = DateTime.UtcNow.Date,
                    authorized_date = DateTime.UtcNow.Date,
                    pending = false,
                    personal_finance_category = new
                    {
                        primary = "TRANSPORTATION",
                        detailed = "TAXIS_AND_RIDE_SHARES"
                    }
                },
                new
                {
                    transaction_id = "txn-003",
                    account_id = "acc-checking-1",
                    amount = 9.99m,
                    iso_currency_code = "USD",
                    merchant_name = "Netflix",
                    name = "Netflix subscription",
                    date = DateTime.UtcNow.Date,
                    authorized_date = DateTime.UtcNow.Date,
                    pending = false,
                    personal_finance_category = new
                    {
                        primary = "ENTERTAINMENT",
                        detailed = "TV_AND_MOVIES"
                    }
                }
            },
            modified = new object[] { },
            removed = new object[] { },
            next_cursor = "cursor-456",
            has_more = false
        });

        var gateway = CreateGateway(handler);

        // Act
        var result = await gateway.SyncTransactionsAsync(
            new AccountLinkProviderTransactionsSyncRequest(
                Guid.NewGuid(),
                Guid.NewGuid(),
                Guid.NewGuid(),
                "item-sandbox-123",
                ProtectAccessToken("access-sandbox-token"),
                null));

        // Assert
        result.Transactions.Should().HaveCount(2);

        result.Transactions[0].Category.Should().Be("transport");
        result.Transactions[0].SubCategory.Should().Be("ride_hailing");

        result.Transactions[1].Category.Should().Be("subscriptions");
        result.Transactions[1].SubCategory.Should().Be("streaming");
    }
}
