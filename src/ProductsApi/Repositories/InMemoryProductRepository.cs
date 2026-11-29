using ProductsApi.Models;
using System.Collections.Concurrent;

namespace ProductsApi.Repositories;

public class InMemoryProductRepository : IProductRepository
{
    private readonly ConcurrentDictionary<Guid, Product> _items = new();

    public Task<IReadOnlyCollection<Product>> GetAllAsync(int limit, CancellationToken ct = default) =>
        Task.FromResult<IReadOnlyCollection<Product>>(_items.Values.OrderBy(p => p.CreatedAt).Take(limit).ToList());

    public Task<Product?> GetAsync(Guid id, CancellationToken ct = default) =>
        Task.FromResult(_items.GetValueOrDefault(id));

    public Task<Product> AddAsync(ProductRequest request, CancellationToken ct = default)
    {
        var product = new Product(Guid.NewGuid(), request.Name!.Trim(), request.Price, DateTimeOffset.UtcNow);
        _items[product.Id] = product;
        return Task.FromResult(product);
    }

    public Task<Product?> UpdateAsync(Guid id, ProductRequest request, CancellationToken ct = default)
    {
        if (!_items.TryGetValue(id, out var existing)) return Task.FromResult<Product?>(null);
        var updated = existing with { Name = request.Name!.Trim(), Price = request.Price };
        _items[id] = updated;
        return Task.FromResult<Product?>(updated);
    }

    public Task<bool> DeleteAsync(Guid id, CancellationToken ct = default) =>
        Task.FromResult(_items.TryRemove(id, out _));
}