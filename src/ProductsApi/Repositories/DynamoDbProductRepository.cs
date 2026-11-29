using Amazon.DynamoDBv2;
using Amazon.DynamoDBv2.Model;
using ProductsApi.Models;
using System.Globalization;

namespace ProductsApi.Repositories;

public sealed class DynamoDbProductRepository : IProductRepository
{
    private readonly IAmazonDynamoDB db;
    private readonly string tableName;

    public DynamoDbProductRepository(IAmazonDynamoDB db, string tableName)
    {
        this.db = db;
        this.tableName = tableName;
    }

    public async Task<IReadOnlyCollection<Product>> GetAllAsync(int limit, CancellationToken ct = default)
    {
        // Scan reads the table page by page: fine for a lab, an anti-pattern for large tables
        var response = await db.ScanAsync(new ScanRequest { TableName = tableName, Limit = limit }, ct);
        return (response.Items ?? []).Select(ToProduct).OrderBy(p => p.CreatedAt).ToList();
    }

    public async Task<Product?> GetAsync(Guid id, CancellationToken ct = default)
    {
        var response = await db.GetItemAsync(new GetItemRequest
        {
            TableName = tableName,
            Key = Key(id),
            ConsistentRead = true   // read-your-own-writes; costs 2x an eventually consistent read
        }, ct);
        return response.Item is { Count: > 0 } item ? ToProduct(item) : null;
    }

    public async Task<Product> AddAsync(ProductRequest request, CancellationToken ct = default)
    {
        var product = new Product(Guid.NewGuid(), request.Name!.Trim(), request.Price, DateTimeOffset.UtcNow);
        await db.PutItemAsync(new PutItemRequest
        {
            TableName = tableName,
            Item = ToItem(product),
            ConditionExpression = "attribute_not_exists(id)"   // never overwrite silently
        }, ct);
        return product;
    }

    public async Task<Product?> UpdateAsync(Guid id, ProductRequest request, CancellationToken ct = default)
    {
        try
        {
            var response = await db.UpdateItemAsync(new UpdateItemRequest
            {
                TableName = tableName,
                Key = Key(id),
                UpdateExpression = "SET #n = :name, #p = :price",
                ConditionExpression = "attribute_exists(id)",   // update only if it exists -> else 404
                ExpressionAttributeNames = new() { ["#n"] = "name", ["#p"] = "price" },   // "name" is a reserved word
                ExpressionAttributeValues = new()
                {
                    [":name"] = new AttributeValue { S = request.Name!.Trim() },
                    [":price"] = new AttributeValue { N = request.Price.ToString(CultureInfo.InvariantCulture) }
                },
                ReturnValues = ReturnValue.ALL_NEW
            }, ct);
            return ToProduct(response.Attributes);
        }
        catch (ConditionalCheckFailedException)
        {
            return null;
        }
    }

    public async Task<bool> DeleteAsync(Guid id, CancellationToken ct = default)
    {
        try
        {
            await db.DeleteItemAsync(new DeleteItemRequest
            {
                TableName = tableName,
                Key = Key(id),
                ConditionExpression = "attribute_exists(id)"
            }, ct);
            return true;
        }
        catch (ConditionalCheckFailedException)
        {
            return false;
        }
    }

    private static Dictionary<string, AttributeValue> Key(Guid id) =>
        new() { ["id"] = new AttributeValue { S = id.ToString() } };

    private static Dictionary<string, AttributeValue> ToItem(Product p) => new()
    {
        ["id"] = new AttributeValue { S = p.Id.ToString() },
        ["name"] = new AttributeValue { S = p.Name },
        ["price"] = new AttributeValue { N = p.Price.ToString(CultureInfo.InvariantCulture) },
        ["createdAt"] = new AttributeValue { S = p.CreatedAt.ToString("O") }
    };

    private static Product ToProduct(Dictionary<string, AttributeValue> item) => new(
        Guid.Parse(item["id"].S),
        item["name"].S,
        decimal.Parse(item["price"].N, CultureInfo.InvariantCulture),
        DateTimeOffset.Parse(item["createdAt"].S, CultureInfo.InvariantCulture));
}