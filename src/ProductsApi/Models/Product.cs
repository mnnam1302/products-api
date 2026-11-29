namespace ProductsApi.Models;

public record Product(Guid Id, string Name, decimal Price, DateTimeOffset CreatedAt);