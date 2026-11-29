using ProductsApi.Models;

namespace ProductsApi.Repositories;

public interface IProductRepository
{
    Task<IReadOnlyCollection<Product>> GetAllAsync(int limit, CancellationToken ct = default);
    Task<Product?> GetAsync(Guid id, CancellationToken ct = default);
    Task<Product> AddAsync(ProductRequest request, CancellationToken ct = default);
    Task<Product?> UpdateAsync(Guid id, ProductRequest request, CancellationToken ct = default);
    Task<bool> DeleteAsync(Guid id, CancellationToken ct = default);
}