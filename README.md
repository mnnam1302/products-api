# products-api — AWS Lambda + API Gateway lab

ASP.NET Core Minimal API (.NET 10) running on AWS Lambda (managed runtime `dotnet10`),
exposed through API Gateway (REST API, Lambda proxy integration).

## Environment
| Item | Value |
|---|---|
| Account | 283391396849 (Free plan, Builder ID login) |
| Region | ap-southeast-2 (Sydney) |
| CLI profile | `lab` (`aws login --profile lab --region ap-southeast-2`) |
| Invoke URL (dev) | https://hhztkkywrf.execute-api.ap-southeast-2.amazonaws.com/dev |

## Architecture
```
curl ──HTTPS──► API Gateway REST (Regional), stage dev, /{proxy+} ANY
                  │  access log ──► /aws/apigateway/products-api-dev-access
                  │  execution log (ERROR only) ──► API-Gateway-Execution-Logs_hhztkkywrf/dev
                  └─ AWS_PROXY ──► Lambda products-api-dev-fn (handler: ProductsApi)
                                      │  JSON logs ──► /aws/lambda/products-api-dev-fn
                                      └─ ASP.NET Core routing ──► /health, /products CRUD, /debug/boom (dev only)
```

## AWS resources (teardown inventory)
| Resource | Name / ID | Phase | Notes |
|---|---|---|---|
| Budget | lab-monthly-guardrail | 0 | $5, credits excluded, alerts 20% / 100% / forecast 100%. **Keep** |
| Log group | /aws/lambda/products-api-dev-fn | 2 | 7 days, Standard |
| IAM role | products-api-dev-role | 2 | Trust: lambda.amazonaws.com; inline `write-own-logs` only |
| Lambda | products-api-dev-fn | 2 | dotnet10, x86_64, 512 MB, 10 s, LogFormat JSON (app INFO, system INFO) |
| Lambda env var | Features__EnableFailureEndpoint=true | 4 | Enables /debug/boom. **dev only** |
| REST API | products-api-dev-api (hhztkkywrf) | 3 | Regional, /{proxy+} ANY |
| Lambda permission | resource policy on the function | 3 | apigateway.amazonaws.com, SourceArn = this API |
| Stage | dev | 3–4 | Throttle 5/10 (temporary), access logs ON, execution logs ERROR, data trace OFF |
| Log group | /aws/apigateway/products-api-dev-access | 4 | 7 days, API Gateway access log (JSON) |
| Log group | API-Gateway-Execution-Logs_hhztkkywrf/dev | 4 | 7 days, pre-created so it isn't "Never expire" |
| IAM role | apigw-account-cloudwatch-role | 4 | **Account-level, shared** by all REST APIs in the region. Tag Project=shared |
| API Gateway account setting | cloudwatchRoleArn | 4 | Points to the role above |
| Logs Insights queries | folder `products-api` | 4 | Saved queries (free) |

Teardown order (Phase 9): bottom-up. Keep the budget. Decide separately about the shared account role.

## Naming and tags
- Name: `products-api-<env>-<thing>`
- Tags: `Project=products-api` · `Env=dev` · `Owner=kodi` · `ManagedBy=console` (terraform from Phase 7)
- Shared, account-level resources: `Project=shared`

## Repository layout
| Path | Purpose |
|---|---|
| `src/ProductsApi/Program.cs` | Endpoints, DI, logging config |
| `src/ProductsApi/Products.cs` | Domain + repository (in-memory) |
| `src/ProductsApi/Observability.cs` | Request-logging middleware + exception handler |
| `events/` | Lambda proxy event payloads → `aws lambda invoke` (bypasses API Gateway) |
| `tests/` | HTTP bodies + `.http` file → curl / Visual Studio via API Gateway |
| `artifacts/` | Build output, git-ignored |

## Build and deploy (code only)
```powershell
cd src/ProductsApi
dotnet lambda package -c Release --framework net10.0 --function-architecture x86_64 -o ..\..\artifacts\products-api.zip
cd ..\..
aws lambda update-function-code --function-name products-api-dev-fn --zip-file fileb://artifacts/products-api.zip
aws lambda wait function-updated --function-name products-api-dev-fn
```

## Test
```powershell
$apiId = "hhztkkywrf"
$base  = "https://$apiId.execute-api.ap-southeast-2.amazonaws.com/dev"

aws lambda invoke --function-name products-api-dev-fn --payload fileb://events/health.json response.json   # direct
curl.exe -i "$base/health"                                                                                    # via API Gateway
curl.exe -i -X POST "$base/products" -H "Content-Type: application/json" --data "@tests/product.json"
curl.exe -i "$base/debug/boom"                                                                                # failure drill (dev)
```

## Observability

### IDs map
| ID | Seen in | Created by | Search with |
|---|---|---|---|
| `x-amzn-RequestId` header | response | API Gateway | access log `requestId`; Lambda log `apiGatewayRequestId` |
| `x-amz-apigw-id` header | response | API Gateway | access log `extendedRequestId` |
| `lambdaRequestId` | access log | Lambda | Lambda log `requestId` |
| `X-Amzn-Trace-Id` (Root=1-...) | response | API Gateway (X-Ray format) | Lambda log `traceId` |
| `traceId` in ProblemDetails body (00-...) | response body | ASP.NET Core | **not logged** → use `requestId` in the body instead (if the support-ID fix is applied) |

### Log fields (Lambda, JSON format)
Request line: `level`, `requestId` (Lambda), `traceId`, `method`, `path`, `statusCode`, `durationMs`, `apiGatewayRequestId`, `coldStart`
Exception: `level=Error`, `errorType`, `errorMessage`, `stackTrace`
Level by status: 5xx → Error, 4xx → Warning, else Information

### Tracing runbook (failed request)
1. Get `x-amzn-RequestId` (header, or `requestId` in the error body) + approximate time.
2. Logs Insights → `/aws/apigateway/products-api-dev-access`:
   ```
   fields @timestamp, status, httpMethod, path, responseLatency, integrationLatency, integrationStatus, lambdaRequestId, errorType
   | filter requestId = "<x-amzn-RequestId>"
   ```
   - `errorType` filled (THROTTLED, INTEGRATION_TIMEOUT, MISSING_AUTHENTICATION_TOKEN...) → **gateway problem**
   - `errorType = "-"` and `integrationStatus = 500` → **app problem**, continue
3. Logs Insights → `/aws/lambda/products-api-dev-fn`:
   ```
   fields @timestamp, level, message, errorType, errorMessage, stackTrace
   | filter requestId = "<lambdaRequestId>" or apiGatewayRequestId = "<x-amzn-RequestId>"
   | sort @timestamp asc
   ```

### Other saved queries (Lambda log group)
```
# All failing requests
fields @timestamp, statusCode, method, path, apiGatewayRequestId
| filter level in ["Warning", "Error"] and ispresent(statusCode)
| sort @timestamp desc
```
```
# Cold starts
filter type = "platform.report" and ispresent(record.metrics.initDurationMs)
| stats count(*) as coldStarts, avg(record.metrics.initDurationMs) as avgInitMs, max(record.metrics.initDurationMs) as maxInitMs
```

### Logging cost decisions
| Setting | Choice | Why |
|---|---|---|
| Lambda log retention | 7 days | Default is never expire |
| API Gateway access logs | ON | Only record of requests rejected before Lambda (403/429/504) |
| API Gateway execution logs | ERROR only | INFO is many lines per request |
| Data tracing | OFF | Full bodies = cost + PII risk; never in prod |
| Detailed metrics | OFF | Billed per metric |
| Log class | Standard | Infrequent Access has no subscription filters (needed for New Relic forwarding) |

## Error source cheat sheet
| Response | Produced by | Usual cause |
|---|---|---|
| ProblemDetails JSON | App | Validation / not found / handled exception |
| 403 Missing Authentication Token | API Gateway | Wrong path or stage, or not deployed |
| 500 with no Lambda log | API Gateway | Missing invoke permission |
| 502 Internal server error | API Gateway | Lambda crashed or returned a malformed response |
| 504 | API Gateway | Integration timeout (29 s) |
| 429 Too Many Requests | API Gateway | Throttling |

## Measurements
### Account limits (Phase 0)
- Lambda concurrent executions: ___
- API Gateway account throttle (rate / burst): ___ / ___

### Cold start baseline (Phase 2: 512 MB, x86_64, JIT)
| Metric | Value |
|---|---|
| Init Duration | 356 ms |
| First request Duration | 820 ms |
| Warm Duration (same route) | ___ ms |
| Max Memory Used | 92 MB |

### Drill result (Phase 4)
| Item | Value |
|---|---|
| x-amzn-RequestId | 327744fb-a4ae-4dc6-b9a9-9e7748c4bb01 |
| lambdaRequestId | d462ec13-c1c4-4437-b49a-53272a0c83d1 |
| responseLatency / integrationLatency | 209 ms / 207 ms (gateway overhead ≈ 2 ms) |
| Verdict | App error (integrationStatus 500, errorType "-") |

## Learnings
- Handler `ProductsApi` = executable assembly; ASP.NET Core routing picks the endpoint, not Lambda.
- In-memory state is per execution environment → different calls can return different data. Fix: DynamoDB (Phase 6).
- Console auto-creates the Lambda invoke permission; Terraform needs `aws_lambda_permission`.
- API Gateway config changes need a **deployment**; stage settings (logs, throttling) apply immediately.
- `Location` header includes `/dev`? ___
- One JSON producer only: Lambda native JSON format + ILambdaLogger. A second JSON logger would double-encode.
- Pre-create log groups with retention; services otherwise create them as "Never expire".
- `Amazon.Lambda.Core.LogLevel` vs `Microsoft.Extensions.Logging.LogLevel` → use a using alias.
- Init phase is billed; the first-request JIT cost is part of the user-visible cold start.

## Progress
- [x] Phase 0 — Guardrails
- [x] Phase 1 — Minimal API locally, packaged zip
- [x] Phase 2 — IAM role + Lambda (console)
- [x] Phase 3 — API Gateway REST + public URL (DoD 1)
- [x] Phase 4 — Structured logging + tracing failures (DoD 2)
- [ ] Phase 5 — Throttling with justification (DoD 3)
- [ ] Phase 6 — DynamoDB + Parameter Store (optional)
- [ ] Phase 7 — Terraform (DoD 4)
- [ ] Phase 8 — GitHub Actions CI/CD (DoD 5)
- [ ] Phase 9 — Teardown, zero cost (DoD 6)


## Decision: API Gateway stage throttling (dev)
- **Values:** rate = 10 rps, burst = 20 (stage default */*). Load test skipped (lab); revisit before any real traffic.
- **Inputs:** Lambda concurrency C = 400 (unreserved 400); API Gateway account limit 10000 rps / 5000 burst;
  latency measured pessimistically (n=3, all first-hit after deploy): p50 ≈ 850 ms. Warm latency not measured.
- **Capacity check:** even at 850 ms, 400 ÷ 0.85 ≈ 470 rps sustainable ≫ 10 rps. Burst 20 ≪ C 400,
  so spikes get a clean 429 from the gateway, not Lambda throttling.
- **Cost check:** worst-case abuse at 10 rps ≈ 0.86M requests/day ≈ $3–4/day; budget alert ($1) detects within hours.
- **Traffic check:** expected < 5 rps sustained, spikes ≤ 20 (tests, parallel calls) → not throttled.
- **Scope limits:** applies to all clients combined (no per-client fairness → usage plans if needed);
  no per-route limits possible with /{proxy+} ANY.
- **Not done:** reserved concurrency (optional; would be 20 = burst), load test.
- **Revisit when:** real traffic data, per-client requirement, or a downstream dependency (DynamoDB) is added.