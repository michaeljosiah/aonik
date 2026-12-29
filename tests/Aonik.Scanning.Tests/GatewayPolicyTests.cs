using System.Net;
using System.Security.Claims;
using Aonik.ScanGateway;
using Aonik.Scanning;

namespace Aonik.Scanning.Tests;

public sealed class GatewayPolicyTests
{
    private static readonly Guid Tenant = Guid.Parse("11111111-1111-4111-8111-111111111111");
    private static readonly Guid Allowed = Guid.Parse("22222222-2222-4222-8222-222222222222");
    private static readonly Guid Other = Guid.Parse("33333333-3333-4333-8333-333333333333");

    [Fact]
    public void RequiresExactTenantCallerAndRole()
    {
        var allowed = new HashSet<Guid> { Allowed };
        Assert.True(GatewayAccessPolicy.IsAllowed(Principal(Tenant, Allowed, true), Tenant, allowed));
        Assert.False(GatewayAccessPolicy.IsAllowed(Principal(Other, Allowed, true), Tenant, allowed));
        Assert.False(GatewayAccessPolicy.IsAllowed(Principal(Tenant, Other, true), Tenant, allowed));
        Assert.False(GatewayAccessPolicy.IsAllowed(Principal(Tenant, Allowed, false), Tenant, allowed));
        Assert.False(GatewayAccessPolicy.IsAllowed(Principal(Tenant, Allowed, true, delegated: true), Tenant, allowed));
        Assert.False(GatewayAccessPolicy.IsAllowed(new ClaimsPrincipal(new ClaimsIdentity()), Tenant, allowed));
    }

    [Fact]
    public void FreshSignatureRequiresKnownRecentDatabaseDate()
    {
        var now = DateTimeOffset.Parse("2026-12-29T16:00:00Z");
        var age = TimeSpan.FromHours(48);
        Assert.True(ClamdTransport.IsFreshVersion("ClamAV 1.4.3/27001/Tue Dec 29 15:00:00 2026", age, now));
        Assert.False(ClamdTransport.IsFreshVersion("ClamAV 1.4.3/27001/Fri Dec 25 15:00:00 2026", age, now));
        Assert.False(ClamdTransport.IsFreshVersion("ClamAV 1.4.3/27001/Tue Dec 29 17:00:00 2026", age, now));
        Assert.False(ClamdTransport.IsFreshVersion("ClamAV 1.4.3/not-loaded", age, now));
        Assert.False(ClamdTransport.IsFreshVersion(null, age, now));
    }

    [Theory]
    [InlineData("127.0.0.1", true)]
    [InlineData("10.0.0.1", true)]
    [InlineData("172.16.10.1", true)]
    [InlineData("192.168.0.1", true)]
    [InlineData("8.8.8.8", false)]
    [InlineData("172.32.1.1", false)]
    [InlineData("169.254.169.254", false)]
    public void DaemonPrivateAddressPolicy(string ip, bool expected) =>
        Assert.Equal(expected, ClamdTransport.IsPrivate(IPAddress.Parse(ip)));

    private static ClaimsPrincipal Principal(Guid tenant, Guid caller, bool role, bool delegated = false)
    {
        var claims = new List<Claim> { new("tid", tenant.ToString()), new("oid", caller.ToString()) };
        if (role) claims.Add(new("roles", "Scan.Execute"));
        if (delegated) claims.Add(new("scp", "scan"));
        return new ClaimsPrincipal(new ClaimsIdentity(claims, "test"));
    }
}
