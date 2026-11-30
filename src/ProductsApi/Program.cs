using Amazon.DynamoDBv2;
using ProductsApi;
using ProductsApi.Models;
using ProductsApi.Repositories;
using System.Security.Cryptography;
using System.Text;

var builder = WebApplication.CreateBuilder(args);

// Add services to the container.

// Zip the project into /artifacts
/*
 cd D:\Code\DevOps\F8\basic\products-api\src\ProductsApi
 dotnet lambda package -c Release --framework net10.0 --function-architecture x86_64 -o ..\..\artifacts\products-api.zip
 */

// Parameter Store: only when a path is set (in Lambda).
// Not optional -> if the role can't read it, the function fails at INIT (fail fast, visible in logs).
var ssmPath = builder.Configuration["ParameterStorePath"];
if (!string.IsNullOrWhiteSpace(ssmPath))
{
    builder.Configuration.AddSystemsManager(ssmPath);
}

// Lambda: active only inside Lambda, a no-op under `dotnet run`.
// RestApi must match the API Gateway type we build in Phase 3.
builder.Services.AddAWSLambdaHosting(LambdaEventSource.RestApi);

builder.Services.AddProblemDetails();
builder.Services.AddExceptionHandler<LoggingExceptionHandler>();

// DynamoDB: when a table is configured, in-memory otherwise (local dev)
var tableName = builder.Configuration["Products:TableName"];
if (!string.IsNullOrWhiteSpace(tableName))
{
    builder.Services.AddSingleton<IAmazonDynamoDB>(_ => new AmazonDynamoDBClient());
    builder.Services.AddSingleton<IProductRepository>(sp => 
        new DynamoDbProductRepository(sp.GetRequiredService<IAmazonDynamoDB>(), tableName));
}
else
{
    builder.Services.AddSingleton<IProductRepository, InMemoryProductRepository>();
}

var app = builder.Build();

app.UseMiddleware<RequestLoggingMiddleware>();   // NEW: first, so it sees the final status code
app.UseExceptionHandler();
app.UseStatusCodePages();

// NEW: failure drill endpoint, OFF unless explicitly enabled by configuration
if (app.Configuration.GetValue<bool>("Features:EnableFailureEndpoint"))
{
    app.MapGet("/debug/boom", () =>
    {
        throw new InvalidOperationException("Simulated failure for the tracing drill");
    });
}

# region Endpoints

app.MapGet("/health", () => Results.Ok(new { status = "Product API is running" }));

var products = app.MapGroup("/products");

products.MapGet("/", async (IProductRepository repo, IConfiguration cfg, CancellationToken ct) =>
    Results.Ok(await repo.GetAllAsync(cfg.GetValue("Products:MaxPageSize", 50), ct)));

products.MapGet("/{id:guid}", async (Guid id, IProductRepository repo, CancellationToken ct) =>
    await repo.GetAsync(id, ct) is { } p ? Results.Ok(p) : Results.NotFound());

products.MapPost("/", async (ProductRequest req, IProductRepository repo, CancellationToken ct) =>
{
    if (Validate(req) is { } errors) return Results.ValidationProblem(errors);
    var created = await repo.AddAsync(req, ct);
    return Results.Created($"/products/{created.Id}", created);
});

products.MapPut("/{id:guid}", async (Guid id, ProductRequest req, IProductRepository repo, CancellationToken ct) =>
{
    if (Validate(req) is { } errors) return Results.ValidationProblem(errors);
    return await repo.UpdateAsync(id, req, ct) is { } p ? Results.Ok(p) : Results.NotFound();
});

products.MapDelete("/{id:guid}", async (Guid id, HttpRequest http, IConfiguration cfg, IProductRepository repo, CancellationToken ct) =>
{
    if (!IsAdmin(http, cfg))
    {
        return Results.Unauthorized();
    }

    return await repo.DeleteAsync(id, ct) ? Results.NoContent() : Results.NotFound();
});

# endregion

app.Run();

static Dictionary<string, string[]>? Validate(ProductRequest r)
{
    var errors = new Dictionary<string, string[]>();
    if (string.IsNullOrWhiteSpace(r.Name))
    {
        errors["name"] = ["Name is required."];
    }

    if (r.Price <= 0)
    {
        errors["price"] = ["Price must be greater than 0."];
    }

    return errors.Count > 0 ? errors : null;
}

// Demo-only shared-secret check (real auth = JWT/Cognito authorizer, see Part 3)
static bool IsAdmin(HttpRequest http, IConfiguration cfg)
{
    var expected = cfg["Admin:ApiKey"];
    var provided = http.Headers["X-Admin-Key"].ToString();
    if (string.IsNullOrEmpty(expected) || string.IsNullOrEmpty(provided))
    {
        return false; // fail closed
    }

    return CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(expected), Encoding.UTF8.GetBytes(provided));
}