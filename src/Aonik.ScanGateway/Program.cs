using Aonik.ScanGateway;

var builder = WebApplication.CreateBuilder(args);
GatewayApplication.Configure(builder);
var app = builder.Build();
GatewayApplication.MapRoutes(app);
app.Run();
