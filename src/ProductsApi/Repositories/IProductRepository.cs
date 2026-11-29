using ProductsApi.Models;

namespace ProductsApi.Repositories;

public interface IProductRepository
{
    IReadOnlyCollection<Product> GetAll();
    Product? Get(Guid id);
    Product Add(ProductRequest request);
    Product? Update(Guid id, ProductRequest request);
    bool Delete(Guid id);
}