using ProductsApi;
using ProductsApi.Models;
using ProductsApi.Repositories;

var builder = WebApplication.CreateBuilder(args);

// Add services to the container.

// Zip the project into /artifacts
/*
 cd D:\Code\DevOps\F8\basic\products-api\src\ProductsApi
 dotnet lambda package -c Release --framework net10.0 --function-architecture x86_64 -o ..\..\artifacts\products-api.zip
 */


// The bridge: active only inside Lambda, a no-op under `dotnet run`.
// RestApi must match the API Gateway type we build in Phase 3.
builder.Services.AddAWSLambdaHosting(LambdaEventSource.RestApi);

builder.Services.AddProblemDetails();

builder.Services.AddSingleton<IProductRepository, InMemoryProductRepository>();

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

app.MapGet("/health", () => Results.Ok(new { status = "Product API is running." }));

var products = app.MapGroup("/products");

products.MapGet("/", (IProductRepository repo) => Results.Ok(repo.GetAll()));

products.MapGet("/{id:guid}", (Guid id, IProductRepository repo) =>
    repo.Get(id) is { } p ? Results.Ok(p) : Results.NotFound());

products.MapPost("/", (ProductRequest req, IProductRepository repo) =>
{
    if (Validate(req) is { } errors) return Results.ValidationProblem(errors);
    var created = repo.Add(req);
    return Results.Created($"/products/{created.Id}", created);
});

products.MapPut("/{id:guid}", (Guid id, ProductRequest req, IProductRepository repo) =>
{
    if (Validate(req) is { } errors) return Results.ValidationProblem(errors);
    return repo.Update(id, req) is { } p ? Results.Ok(p) : Results.NotFound();
});

products.MapDelete("/{id:guid}", (Guid id, IProductRepository repo) =>
    repo.Delete(id) ? Results.NoContent() : Results.NotFound());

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