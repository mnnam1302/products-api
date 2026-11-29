using ProductsApi.Models;
using System.Collections.Concurrent;

namespace ProductsApi.Repositories;

public class InMemoryProductRepository : IProductRepository
{
    private readonly ConcurrentDictionary<Guid, Product> _items = new();

    public IReadOnlyCollection<Product> GetAll() =>
        _items.Values.OrderBy(p => p.CreatedAt).ToList();

    public Product? Get(Guid id) => _items.GetValueOrDefault(id);

    public Product Add(ProductRequest request)
    {
        var product = new Product(Guid.NewGuid(), request.Name!.Trim(), request.Price, DateTimeOffset.UtcNow);
        _items[product.Id] = product;
        return product;
    }

    public Product? Update(Guid id, ProductRequest request)
    {
        if (!_items.TryGetValue(id, out var existing)) return null;
        var updated = existing with { Name = request.Name!.Trim(), Price = request.Price };
        _items[id] = updated;
        return updated;
    }

    public bool Delete(Guid id) => _items.TryRemove(id, out _);
}