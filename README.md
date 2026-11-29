# products-api — AWS Lambda + API Gateway lab

ASP.NET Core Minimal API (.NET 10) on AWS Lambda (managed runtime `dotnet10`), exposed through
API Gateway (REST, Lambda proxy integration), persisting to DynamoDB, configured via Parameter Store.

## Environment
| Item | Value |
|---|---|
| Account | 283391396849 (Free plan, Builder ID login) |
| Region | ap-southeast-2 (Sydney) |
| CLI profile | `lab` (`aws login --profile lab --region ap-southeast-2`) |
| Invoke URL (dev) | https://hhztkkywrf.execute-api.ap-southeast-2.amazonaws.com/dev |

## Architecture
```
curl ──HTTPS──► API Gateway REST (Regional), stage dev, /{proxy+} ANY, throttle 10/20
                  │  access log ──► /aws/apigateway/products-api-dev-access
                  │  execution log (ERROR) ──► API-Gateway-Execution-Logs_hhztkkywrf/dev
                  └─ AWS_PROXY ──► Lambda products-api-dev-fn (handler: ProductsApi)
                                      │  init: GetParametersByPath /products-api/dev/ ──► Parameter Store (KMS aws/ssm)
                                      │  JSON logs ──► /aws/lambda/products-api-dev-fn
                                      └─ requests ──► DynamoDB products-api-dev-products (on-demand, PK id)
```

## AWS resources (teardown inventory)
| Resource | Name / ID | Phase | Notes |
|---|---|---|---|
| Budget | lab-monthly-guardrail | 0 | $5, credits excluded, alerts 20% / 100% / forecast 100%. **Keep** |
| Log group | /aws/lambda/products-api-dev-fn | 2 | 7 days, Standard |
| IAM role | products-api-dev-role | 2, 6 | Trust: lambda.amazonaws.com. Inline: `write-own-logs`, `products-data-access` |
| Lambda | products-api-dev-fn | 2 | dotnet10, x86_64, 512 MB, 10 s, LogFormat JSON (app INFO, system INFO) |
| Lambda env vars | Features__EnableFailureEndpoint=true · Products__TableName · ParameterStorePath | 4, 6 | **No secrets in env vars** |
| REST API | products-api-dev-api (hhztkkywrf) | 3 | Regional, /{proxy+} ANY |
| Lambda permission | resource policy on the function | 3 | apigateway.amazonaws.com, SourceArn = this API |
| Stage | dev | 3–5 | Throttle **10/20** (justified), access logs ON, execution logs ERROR, data trace OFF |
| Log group | /aws/apigateway/products-api-dev-access | 4 | 7 days |
| Log group | API-Gateway-Execution-Logs_hhztkkywrf/dev | 4 | 7 days, pre-created |
| IAM role | apigw-account-cloudwatch-role | 4 | **Account-level, shared**. Tag Project=shared |
| API Gateway account setting | cloudwatchRoleArn | 4 | Points to the role above |
| DynamoDB table | products-api-dev-products | 6 | On-demand, PK `id` (S), AWS-owned encryption, PITR off, deletion protection off (lab) |
| SSM parameter | /products-api/dev/Products/MaxPageSize | 6 | String, `50` |
| SSM parameter | /products-api/dev/Admin/ApiKey | 6 | SecureString, KMS `alias/aws/ssm` |
| Logs Insights queries | folder `products-api` | 4 | Saved queries (free) |

Teardown (Phase 9): bottom-up. Keep the budget. Decide separately about the shared account role.

## Naming and tags
- Name: `products-api-<env>-<thing>` · SSM path: `/products-api/<env>/<Section>/<Key>`
- Tags: `Project=products-api` · `Env=dev` · `Owner=kodi` · `ManagedBy=console` (terraform from Phase 7)
- Shared, account-level resources: `Project=shared`

## Repository layout
| Path | Purpose |
|---|---|
| `src/ProductsApi/Program.cs` | Endpoints, DI, config sources, logging |
| `src/ProductsApi/Products.cs` | Domain + `IProductRepository` (async) + InMemory / DynamoDB implementations |
| `src/ProductsApi/Observability.cs` | Request-logging middleware + exception handler |
| `events/` | Lambda proxy event payloads → `aws lambda invoke` (bypasses API Gateway) |
| `tests/` | HTTP bodies + `.http` file → curl / Visual Studio via API Gateway |
| `artifacts/` | Build output, git-ignored |

## Configuration
| Key | Source | Example | Why there |
|---|---|---|---|
| `Products:TableName` | Lambda env var `Products__TableName` | products-api-dev-products | Infra wiring, not secret |
| `ParameterStorePath` | Lambda env var | /products-api/dev/ | Tells the app where its config lives |
| `Features:EnableFailureEndpoint` | Lambda env var | true (dev only) | Feature flag |
| `Products:MaxPageSize` | Parameter Store (String) | 50 | Tunable, changeable without code change |
| `Admin:ApiKey` | Parameter Store (SecureString) | *** | Secret: encrypted, IAM-scoped, never in env vars |

Local dev (no AWS): no `Products:TableName` → in-memory repository; set `$env:Admin__ApiKey = "local-dev-key"`.
Parameters load **once at init**: a changed value reaches warm environments only after they recycle.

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

curl.exe -i "$base/health"
curl.exe -i -X POST "$base/products" -H "Content-Type: application/json" --data "@tests/product.json"
curl.exe -i "$base/debug/boom"                                                 # failure drill (dev)

$key = aws ssm get-parameter --name /products-api/dev/Admin/ApiKey --with-decryption --query Parameter.Value --output text
curl.exe -i -X DELETE "$base/products/<id>" -H "X-Admin-Key: $key"            # 204 / 404; without header 401
aws dynamodb scan --table-name products-api-dev-products --select COUNT --query Count
```

## Decisions
### API Gateway: REST (not HTTP API)
Mirrors the team stack (method settings, execution logs, usage plans available). Cost difference negligible at lab volume.

### Hosting: mono-lambda, executable handler, proxy integration
ASP.NET Core routes; API Gateway forwards everything. Trade-off: no per-route throttling at the gateway.

### Logging: Lambda native JSON format + ILambdaLogger (not Powertools, for now)
One JSON producer (avoids double encoding). Revisit Powertools for Metrics/EMF or when its ASP.NET Core support is first-class.

### Throttling (dev): rate 10, burst 20
- Inputs: Lambda concurrency C = 400; account 10000/5000; latency pessimistic p50 ≈ 850 ms (first hits).
- Capacity: 400 ÷ 0.85 ≈ 470 rps ≫ 10. Burst 20 ≪ C → clean 429 at the gateway, not Lambda throttling.
- Cost: worst case 10 rps ≈ 0.86M req/day ≈ $3–4/day; budget alert detects within hours.
- Traffic: expected < 5 rps, spikes ≤ 20.
- Limits: all clients combined (no per-client fairness → usage plans); no per-route limits with /{proxy+}.
- Load test skipped (lab). Revisit with real traffic, a per-client need, or new downstreams.

### State: DynamoDB (not in-memory, not RDS)
In-memory = per execution environment, not durable (proved in Phase 3). RDS would need Lambda in a VPC (+ NAT or endpoints),
connection management (RDS Proxy), and idle instance cost. DynamoDB: IAM auth, HTTPS API, no connection limits, pay per request.
Trade-off: access-pattern modeling, no joins; list = Scan (lab only; production → Query + pagination).

### Configuration rule
Wiring → env var (set by IaC). Tunables + secrets → Parameter Store (String / SecureString). Rotation needed → Secrets Manager.

## Observability
### IDs map
| ID | Seen in | Created by | Search with |
|---|---|---|---|
| `x-amzn-RequestId` header | response | API Gateway | access log `requestId`; Lambda log `apiGatewayRequestId` |
| `x-amz-apigw-id` header | response | API Gateway | access log `extendedRequestId` |
| `lambdaRequestId` | access log | Lambda | Lambda log `requestId` |
| `X-Amzn-Trace-Id` (Root=1-...) | response | API Gateway | Lambda log `traceId` |
| `requestId` in ProblemDetails body | response body | App (= x-amzn-RequestId) | same as header ___ (✅ if the support-ID fix is applied) |

### Tracing runbook (failed request)
1. Get `x-amzn-RequestId` (header or error body) + approximate time.
2. Logs Insights → `/aws/apigateway/products-api-dev-access`:
   ```
   fields @timestamp, status, httpMethod, path, responseLatency, integrationLatency, integrationStatus, lambdaRequestId, errorType
   | filter requestId = "<x-amzn-RequestId>"
   ```
   `errorType` filled → gateway problem. `errorType = "-"` and `integrationStatus = 500` → app problem, continue.
3. Logs Insights → `/aws/lambda/products-api-dev-fn`:
   ```
   fields @timestamp, level, message, errorType, errorMessage, stackTrace
   | filter requestId = "<lambdaRequestId>" or apiGatewayRequestId = "<x-amzn-RequestId>"
   | sort @timestamp asc
   ```

### Other saved queries (Lambda log group)
```
fields @timestamp, statusCode, method, path, apiGatewayRequestId
| filter level in ["Warning", "Error"] and ispresent(statusCode)
| sort @timestamp desc
```
```
filter type = "platform.report" and ispresent(record.metrics.initDurationMs)
| stats count(*) as coldStarts, avg(record.metrics.initDurationMs) as avgInitMs, max(record.metrics.initDurationMs) as maxInitMs
```

### Logging cost decisions
| Setting | Choice | Why |
|---|---|---|
| Log retention | 7 days | Default is never expire |
| Access logs | ON | Only record of requests rejected before Lambda |
| Execution logs | ERROR only | INFO = many lines per request |
| Data tracing | OFF | Cost + PII risk |
| Detailed metrics | OFF | Billed per metric |
| Log class | Standard | IA has no subscription filters (New Relic forwarding) |

## Error source cheat sheet
| Response | Produced by | Usual cause |
|---|---|---|
| ProblemDetails JSON | App | Validation / not found / handled exception |
| 401 (DELETE) | App | Missing or wrong `X-Admin-Key` |
| 403 Missing Authentication Token | API Gateway | Wrong path or stage, or not deployed |
| 429 Too Many Requests | API Gateway | Throttling (`errorType = THROTTLED`, no lambdaRequestId) |
| 500 with no Lambda log | API Gateway | Missing invoke permission |
| 502 on every call after deploy | API Gateway / Lambda INIT | Init failure, e.g. `AccessDeniedException ssm:GetParametersByPath` |
| 504 | API Gateway | Integration timeout (29 s) |

## Measurements
### Account limits
- Lambda concurrent executions: 400 (unreserved 400)
- API Gateway account throttle: ___ / ___

### Cold start
| Metric | Phase 2 (no SDK deps) | Phase 6 (SSM + DynamoDB) |
|---|---|---|
| Init Duration | 356 ms | ___ ms |
| First request Duration | 820 ms | ___ ms |
| Warm Duration | ___ ms | ___ ms |
| Max Memory Used | 92 MB | ___ MB |

### Consistency check (Phase 3 vs Phase 6)
| | 8 GETs after 10 parallel POSTs |
|---|---|
| Phase 3 (in-memory) | different counts: ___ |
| Phase 6 (DynamoDB) | identical: ___ (= DynamoDB Count ___) |

### Drill result (Phase 4)
| Item | Value |
|---|---|
| x-amzn-RequestId | 327744fb-a4ae-4dc6-b9a9-9e7748c4bb01 |
| lambdaRequestId | d462ec13-c1c4-4437-b49a-53272a0c83d1 |
| responseLatency / integrationLatency | 209 ms / 207 ms |
| Verdict | App error (integrationStatus 500, errorType "-") |

## Learnings
- Handler `ProductsApi` = executable assembly; ASP.NET Core routing picks the endpoint, not Lambda.
- In-memory state is per execution environment → shared state must live outside (DynamoDB).
- Console auto-creates the Lambda invoke permission; Terraform needs `aws_lambda_permission`.
- API Gateway config needs a deployment; stage settings (logs, throttling) apply immediately.
- One JSON log producer only; pre-create log groups with retention.
- `Amazon.Lambda.Core.LogLevel` vs `Microsoft.Extensions.Logging.LogLevel` → using alias.
- Init is billed; first-request JIT is part of user-visible cold start; never size from a few cold samples.
- Repository interfaces that may do I/O must be async from day one.
- Create AWS SDK clients once (singleton), never per request → connection + credential reuse.
- Conditional writes (`attribute_exists` / `attribute_not_exists`) = atomic existence checks, correct 404s.
- Required config should fail fast at INIT, not at the first request that needs it.
- `Location` header includes `/dev`? ___

## Progress
- [x] Phase 0 — Guardrails
- [x] Phase 1 — Minimal API locally, packaged zip
- [x] Phase 2 — IAM role + Lambda (console)
- [x] Phase 3 — API Gateway REST + public URL (DoD 1)
- [x] Phase 4 — Structured logging + tracing failures (DoD 2)
- [x] Phase 5 — Throttling with justification (DoD 3)
- [x] Phase 6 — DynamoDB + Parameter Store
- [ ] Phase 7 — Terraform (DoD 4)
- [ ] Phase 8 — GitHub Actions CI/CD (DoD 5)
- [ ] Phase 9 — Teardown, zero cost (DoD 6)