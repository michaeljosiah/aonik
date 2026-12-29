using System.Security.Claims;

namespace Aonik.ScanGateway;

public static class GatewayAccessPolicy
{
    // Issuer, audience, signature and lifetime are validated by JwtBearer, then
    // require a tenant-specific app-only managed identity with the assigned role.
    public static bool IsAllowed(ClaimsPrincipal user, Guid tenantId, IReadOnlySet<Guid> callerObjectIds)
    {
        if (user.Identity?.IsAuthenticated != true ||
            user.HasClaim(claim => claim.Type == "scp") ||
            !Guid.TryParse(user.FindFirst("tid")?.Value, out var tenant) || tenant != tenantId ||
            !Guid.TryParse(user.FindFirst("oid")?.Value, out var caller) || !callerObjectIds.Contains(caller))
            return false;
        return user.HasClaim("roles", "Scan.Execute");
    }
}
