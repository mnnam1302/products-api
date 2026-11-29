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
                  └─ AWS_PROXY ──► Lambda products-api-dev-fn (handler: ProductsApi)
                                      └─ ASP.NET Core routing ──► /health, /products CRUD
Lambda logs ──► CloudWatch /aws/lambda/products-api-dev-fn (7 days)
```

## AWS resources (teardown inventory)
| Resource | Name / ID | Created in | Notes |
|---|---|---|---|
| Budget | lab-monthly-guardrail | Phase 0 | $5, credits excluded, alerts 20% / 100% / forecast 100% |
| Log group | /aws/lambda/products-api-dev-fn | Phase 2 | Retention 7 days, Standard class |
| IAM role | products-api-dev-role | Phase 2 | Trust: lambda.amazonaws.com; inline `write-own-logs` only |
| Lambda | products-api-dev-fn | Phase 2 | dotnet10, x86_64, 512 MB, 10 s |
| REST API | products-api-dev-api (hhztkkywrf) | Phase 3 | Regional, /{proxy+} ANY |
| Stage | dev | Phase 3 | Safety throttle: rate 5, burst 10 (temporary) |
| Lambda permission | (resource policy on function) | Phase 3 | apigateway.amazonaws.com, SourceArn = this API |

Keep the budget after teardown; delete everything else.

## Naming and tags
- Name: `products-api-<env>-<thing>`
- Tags: `Project=products-api` · `Env=dev` · `Owner=kodi` · `ManagedBy=console` (terraform from Phase 7)

## Repository layout
| Path | Purpose |
|---|---|
| `src/ProductsApi/` | Minimal API source |
| `events/` | Lambda proxy event payloads → `aws lambda invoke` (bypasses API Gateway) |
| `tests/` | HTTP request bodies and `.http` file → curl / Visual Studio via API Gateway |
| `artifacts/` | Build output (`products-api.zip`), git-ignored |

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

# Direct Lambda (bypass API Gateway)
aws lambda invoke --function-name products-api-dev-fn --payload fileb://events/health.json response.json

# Through API Gateway
curl.exe -i "$base/health"
curl.exe -i -X POST "$base/products" -H "Content-Type: application/json" --data "@tests/product.json"
```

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

## Learnings
- Handler `ProductsApi` = executable assembly; ASP.NET Core routing picks the endpoint, not Lambda.
- In-memory state is per execution environment, so different calls can return different data (Phase 3, step 3.6). Fix in Phase 6: DynamoDB.
- Console auto-creates the Lambda invoke permission; Terraform needs `aws_lambda_permission`.
- API Gateway changes are live only after deploying to a stage.
- `Location` header includes `/dev`? ___

## Progress
- [x] Phase 0 — Guardrails
- [x] Phase 1 — Minimal API locally, packaged zip
- [x] Phase 2 — IAM role + Lambda (console)
- [ ] Phase 3 — API Gateway REST + public URL (DoD 1)
- [ ] Phase 4 — Structured logging + tracing failures (DoD 2)
- [ ] Phase 5 — Throttling with justification (DoD 3)
- [ ] Phase 6 — DynamoDB + Parameter Store (optional)
- [ ] Phase 7 — Terraform (DoD 4)
- [ ] Phase 8 — GitHub Actions CI/CD (DoD 5)
- [ ] Phase 9 — Teardown, zero cost (DoD 6)