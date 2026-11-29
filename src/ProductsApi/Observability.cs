using System.Diagnostics;
using Amazon.Lambda.APIGatewayEvents;
using Amazon.Lambda.Core;
using Microsoft.AspNetCore.Diagnostics;
using LogLevel = Microsoft.Extensions.Logging.LogLevel;

namespace ProductsApi;

// Keys the Lambda hosting library uses to store the raw event and context in HttpContext.Items
internal static class LambdaItems
{
    public const string Context = "LambdaContext";
    public const string Request = "LambdaRequestObject";
}

// One log line per request. Inside Lambda it writes through ILambdaLogger, so with the JSON
// log format every {placeholder} becomes a top-level, queryable field.
public sealed class RequestLoggingMiddleware(RequestDelegate next, ILogger<RequestLoggingMiddleware> logger)
{
    private static bool _coldStart = true;   // static = per execution environment

    public async Task InvokeAsync(HttpContext http)
    {
        var coldStart = _coldStart;
        _coldStart = false;
        var sw = Stopwatch.StartNew();
        try
        {
            await next(http);
        }
        finally
        {
            sw.Stop();
            var apiGwRequestId = (http.Items[LambdaItems.Request] as APIGatewayProxyRequest)?.RequestContext?.RequestId;
            var status = http.Response.StatusCode;
            
            const string template =
                "HTTP {method} {path} responded {statusCode} in {durationMs} ms (apiGatewayRequestId {apiGatewayRequestId}, coldStart {coldStart})";
            
            object?[] args = [http.Request.Method, http.Request.Path.Value, status, sw.ElapsedMilliseconds, apiGwRequestId, coldStart];

            if (http.Items[LambdaItems.Context] is ILambdaContext lambda)
            {
                if (status >= 500) lambda.Logger.LogError(template, args);
                else if (status >= 400) lambda.Logger.LogWarning(template, args);
                else lambda.Logger.LogInformation(template, args);
            }
            else // local `dotnet run`
            {
                var level = status >= 500 ? LogLevel.Error : status >= 400 ? LogLevel.Warning : LogLevel.Information;
                logger.Log(level, template, args);
            }
        }
    }
}

// Logs unhandled exceptions with type, message and stack trace, then lets the default
// ProblemDetails handler write the 500 response (no stack trace leaks to the client).
public sealed class LoggingExceptionHandler(ILogger<LoggingExceptionHandler> logger) : IExceptionHandler
{
    public ValueTask<bool> TryHandleAsync(HttpContext http, Exception ex, CancellationToken ct)
    {
        const string template = "Unhandled exception on {method} {path}";
        
        if (http.Items[LambdaItems.Context] is ILambdaContext lambda)
        {
            lambda.Logger.LogError(ex, template, http.Request.Method, http.Request.Path.Value);
        }
        else
        {
            logger.LogError(ex, template, http.Request.Method, http.Request.Path.Value);
        }

        return ValueTask.FromResult(false);
    }
}