# products-api — AWS Lambda + API Gateway lab

ASP.NET Core Minimal API (.NET 10) on AWS Lambda (managed runtime `dotnet10`), exposed through
API Gateway (REST, Lambda proxy integration), persisting to DynamoDB, configured via Parameter Store.
Built by hand in the console (Phases 0–6), now being rebuilt as code with Terraform (Phase 7).

> **Current state (2026-11-30):** the console-built service (dev) was torn down before Terraform.
> Account-level resources are Terraform-managed. The service is rebuilt by Terraform in Phase 7B (new API id / URL).

## Environment
| Item | Value |
|---|---|
| Account | 283391396849 (Free plan, Builder ID login) |
| Region | ap-southeast-2 (Sydney) |
| CLI / Terraform profile | `lab` (`aws login --profile lab --region ap-southeast-2`); `lab-tf` = credential_process fallback for Terraform |
| Invoke URL (dev) | _rebuilt in 7B_ (old console API `hhztkkywrf` deleted) |

## Target architecture (rebuilt by Terraform in 7B)
```
curl ──HTTPS──► API Gateway REST (Regional), stage dev, /{proxy+} ANY, throttle 10/20
                  │  access log ──► /aws/apigateway/products-api-dev-access
                  │  execution log (ERROR) ──► API-Gateway-Execution-Logs_<api-id>/dev
                  └─ AWS_PROXY ──► Lambda products-api-dev-fn (handler: ProductsApi)
                                      │  init: GetParametersByPath /products-api/dev/ ──► Parameter Store (KMS aws/ssm)
                                      │  JSON logs ──► /aws/lambda/products-api-dev-fn
                                      └─ requests ──► DynamoDB products-api-dev-products (on-demand, PK id)
```

## Infrastructure as Code (Terraform)
| Stack | Path | State | Contains |
|---|---|---|---|
| bootstrap | `infra/bootstrap` | **local**, git-ignored | S3 state bucket `tfstate-283391396849-apse2` (versioned, AES256, TLS-only, private, 90-day noncurrent expiry, prevent_destroy) |
| account | `infra/account` | `s3://tfstate-283391396849-apse2/account/terraform.tfstate` | Budget, API Gateway CloudWatch role + policy attachment, API Gateway account setting (**imported** from console) |
| products-api dev | `infra/envs/dev` | `…/products-api/dev/terraform.tfstate` | _Phase 7B_ |
| products-api prod | `infra/envs/prod` | `…/products-api/prod/terraform.tfstate` | _Phase 7C_ |

Versions: Terraform `>= 1.11, < 2.0` (write-only args) · AWS provider `~> 6.0` · `.terraform.lock.hcl` committed.
Guardrails: `allowed_account_ids` · `default_tags` (ManagedBy=terraform, Stack) · `prevent_destroy` on state bucket, budget, shared role · S3 native locking (`use_lockfile`).

### Rules
- `terraform plan -out tfplan` → review → `terraform apply tfplan` (never a bare `apply`).
- Import plans must show **0 destroy / 0 replace**; after apply, `terraform plan` must show **No changes**.
- Import blocks are migration code: remove after a clean apply; history lives in Git + this README.
- Credentials via `$env:AWS_PROFILE` only — never in `.tf` files. Never commit `*.tfstate`, `tfplan`, `.terraform/`.

### Run
```powershell
$env:AWS_PROFILE = "lab"            # or "lab-tf"
cd infra/account
terraform init
terraform plan -out tfplan
terraform apply tfplan
```

## AWS resources
### Managed by Terraform now
| Resource | Name | Stack | Notes |
|---|---|---|---|
| S3 bucket | tfstate-283391396849-apse2 | bootstrap | Terraform state for all stacks |
| Budget | lab-monthly-guardrail | account | $5/month, metric UnblendedCost, **excludes Credit + Refund**, alerts 20% / 100% actual + 100% forecast |
| IAM role | apigw-account-cloudwatch-role | account | Trust: apigateway.amazonaws.com; AmazonAPIGatewayPushToCloudWatchLogs. **Shared** by all REST APIs in the region |
| API Gateway account setting | cloudwatchRoleArn | account | Singleton per account + region → lives only in the account stack |

### Torn down 2026-11-30, rebuilt by Terraform in 7B
| Resource | Name |
|---|---|
| REST API + stage dev | products-api-dev-api (new id) |
| Lambda + invoke permission + env vars | products-api-dev-fn |
| IAM role (+ inline policies) | products-api-dev-role |
| DynamoDB table | products-api-dev-products |
| SSM parameters | /products-api/dev/Products/MaxPageSize, /products-api/dev/Admin/ApiKey |
| Log groups | /aws/lambda/products-api-dev-fn, /aws/apigateway/products-api-dev-access, API-Gateway-Execution-Logs_<api-id>/dev |

Teardown script (console build): `infra/scripts/teardown-console-dev.ps1`. Logs Insights saved queries (folder `products-api`) were kept.

## Naming and tags
- Name: `products-api-<env>-<thing>` · SSM path: `/products-api/<env>/<Section>/<Key>`
- Tags (via `default_tags`): `Project` · `Env` · `Owner=kodi` · `ManagedBy=terraform` · `Stack`
- Shared, account-level resources: `Project=shared`

## Repository layout
| Path | Purpose |
|---|---|
| `src/ProductsApi/Program.cs` | Endpoints, DI, config sources, logging |
| `src/ProductsApi/Products.cs` | Domain + `IProductRepository` (async) + InMemory / DynamoDB implementations |
| `src/ProductsApi/Observability.cs` | Request-logging middleware + exception handler |
| `events/` | Lambda proxy event payloads → `aws lambda invoke` (bypasses API Gateway) |
| `tests/` | HTTP bodies + `.http` file → curl / Visual Studio via API Gateway |
| `infra/` | Terraform stacks (bootstrap, account, modules, envs) + scripts |
| `artifacts/` | Build output, git-ignored |

## Configuration
| Key | Source | Example | Why there |
|---|---|---|---|
| `Products:TableName` | Lambda env var `Products__TableName` | products-api-dev-products | Infra wiring, not secret |
| `ParameterStorePath` | Lambda env var | /products-api/dev/ | Where the app's config lives |
| `Features:EnableFailureEndpoint` | Lambda env var | true (dev only) | Feature flag |
| `Products:MaxPageSize` | Parameter Store (String) | 50 | Tunable without code change |
| `Admin:ApiKey` | Parameter Store (SecureString) | *** | Secret: encrypted, IAM-scoped, never in env vars or Terraform state (`value_wo`) |

Local dev: no `Products:TableName` → in-memory repository; `$env:Admin__ApiKey = "local-dev-key"`.
Parameters load once at init; changes reach warm environments only after they recycle.

## Build and test (valid again after 7B)
```powershell
cd src/ProductsApi
dotnet lambda package -c Release --framework net10.0 --function-architecture x86_64 -o ..\..\artifacts\products-api.zip

$base = "https://<api-id>.execute-api.ap-southeast-2.amazonaws.com/dev"
curl.exe -i "$base/health"
curl.exe -i -X POST "$base/products" -H "Content-Type: application/json" --data "@tests/product.json"
curl.exe -i "$base/debug/boom"
$key = aws ssm get-parameter --name /products-api/dev/Admin/ApiKey --with-decryption --query Parameter.Value --output text
curl.exe -i -X DELETE "$base/products/<id>" -H "X-Admin-Key: $key"
```

## Decisions
### API Gateway: REST (not HTTP API)
Mirrors the team stack (method settings, execution logs, usage plans). Cost difference negligible at lab volume.

### Hosting: mono-lambda, executable handler, proxy integration
ASP.NET Core routes; API Gateway forwards everything. Trade-off: no per-route throttling at the gateway.

### Logging: Lambda native JSON + ILambdaLogger (not Powertools, for now)
One JSON producer (no double encoding). Revisit for Metrics/EMF or first-class ASP.NET Core support.

### Throttling (dev): rate 10, burst 20
- Inputs: Lambda concurrency 400; account 10000/5000; latency pessimistic p50 ≈ 850 ms (first hits).
- Capacity: 400 ÷ 0.85 ≈ 470 rps ≫ 10; burst 20 ≪ 400 → clean 429 at the gateway.
- Cost: worst case 10 rps ≈ 0.86M req/day ≈ $3–4/day; budget alert detects within hours.
- Traffic: expected < 5 rps, spikes ≤ 20. Limits: all clients combined; no per-route limits with /{proxy+}.
- Load test skipped (lab). Revisit with real traffic, per-client needs, or new downstreams.

### State: DynamoDB (not in-memory, not RDS)
In-memory is per execution environment (proved in Phase 3). RDS needs VPC (+ NAT/endpoints), connection management, idle cost.
DynamoDB: IAM auth, HTTPS API, no connection limits, pay per request. List = Scan (lab only → Query + pagination in prod).

### Configuration rule
Wiring → env var (set by IaC). Tunables + secrets → Parameter Store. Rotation → Secrets Manager.

### Terraform layout
Directory per environment (not workspaces) → separate state, backend and variables per env; no "wrong workspace" applies.
One module per deployable service; no wrapper modules around single resources.
Terraform owns infrastructure; CI owns Lambda code versions (Phase 8) → `ignore_changes` on function code.
Lab compromise: dev and prod share one account. Production: separate accounts, state buckets and deploy roles.

## Observability
### IDs map
| ID | Seen in | Created by | Search with |
|---|---|---|---|
| `x-amzn-RequestId` header | response | API Gateway | access log `requestId`; Lambda log `apiGatewayRequestId` |
| `x-amz-apigw-id` header | response | API Gateway | access log `extendedRequestId` |
| `lambdaRequestId` | access log | Lambda | Lambda log `requestId` |
| `X-Amzn-Trace-Id` (Root=1-...) | response | API Gateway | Lambda log `traceId` |
| `requestId` in ProblemDetails body | response body | App (= x-amzn-RequestId) | same as header (if the support-ID fix is applied) |

### Tracing runbook (failed request)
1. Get `x-amzn-RequestId` (header or error body) + approximate time.
2. Logs Insights → `/aws/apigateway/products-api-dev-access`:
   ```
   fields @timestamp, status, httpMethod, path, responseLatency, integrationLatency, integrationStatus, lambdaRequestId, errorType
   | filter requestId = "<x-amzn-RequestId>"
   ```
   `errorType` filled → gateway problem. `errorType = "-"` and `integrationStatus = 500` → app problem.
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
| 500 with no Lambda log | API Gateway | Missing invoke permission (`aws_lambda_permission` in Terraform) |
| 502 on every call after deploy | Lambda INIT | Init failure, e.g. `AccessDeniedException ssm:GetParametersByPath` |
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
| Phase 6 (DynamoDB) | identical: ___ |

### Drill result (Phase 4)
| Item | Value |
|---|---|
| x-amzn-RequestId | 327744fb-a4ae-4dc6-b9a9-9e7748c4bb01 |
| lambdaRequestId | d462ec13-c1c4-4437-b49a-53272a0c83d1 |
| responseLatency / integrationLatency | 209 ms / 207 ms |
| Verdict | App error (integrationStatus 500, errorType "-") |

## Learnings
### Lambda + API Gateway
- Handler `ProductsApi` = executable assembly; ASP.NET Core routing picks the endpoint, not Lambda.
- In-memory state is per execution environment → shared state must live outside (DynamoDB).
- Console auto-creates the Lambda invoke permission; Terraform needs `aws_lambda_permission`.
- API Gateway config needs a deployment; stage settings (logs, throttling) apply immediately.
- Init is billed; first-request JIT is part of user-visible cold start; never size from a few cold samples.
- `Location` header includes `/dev`? ___

### Code
- One JSON log producer only; `Amazon.Lambda.Core.LogLevel` vs `Microsoft.Extensions.Logging.LogLevel` → using alias.
- Repository interfaces that may do I/O must be async from day one.
- Create AWS SDK clients once (singleton), never per request → connection + credential reuse.
- Conditional writes = atomic existence checks, correct 404s. Required config fails fast at INIT.

### Operations
- Pre-create log groups with retention; services otherwise create them as "Never expire".
- Tag-based inventories miss **global** resources (IAM) and anything left **untagged** (products-api-dev-role had no tags).
- Teardown order matters: API before log groups (else API Gateway recreates its log group); IAM inline policies before role.

### Terraform (7A)
- One directory = one root module = one state. Bootstrap (local state, run once) is separate from everything else.
- `plan -generate-config-out` gives a **draft**: remove computed attributes (`id`, `arn`, `tags_all`…), defaults, per-resource `region`, duplicate tags; replace hard-coded IDs with references; add `prevent_destroy`.
- Remove `managed_policy_arns` / `inline_policy` from generated roles when policies are managed by separate resources (exclusive-management conflicts).
- Import blocks are migration code → remove after apply + clean plan.
- **IaC caught a hidden misconfiguration:** the budget had no credit/refund filter (console change hadn't saved); Terraform added `filter_expression`.
- AWS provider v6 has a per-resource `region` argument; don't hard-code it when it equals the provider region.

## Progress
- [x] Phase 0 — Guardrails
- [x] Phase 1 — Minimal API locally, packaged zip
- [x] Phase 2 — IAM role + Lambda (console)
- [x] Phase 3 — API Gateway REST + public URL (DoD 1)
- [x] Phase 4 — Structured logging + tracing failures (DoD 2)
- [x] Phase 5 — Throttling with justification (DoD 3)
- [x] Phase 6 — DynamoDB + Parameter Store
- [x] Console build torn down (2026-11-30)
- [x] Phase 7A — Terraform state bucket + account stack (imported)
- [ ] Phase 7B — products-api module + dev environment
- [ ] Phase 7C — prod environment, drift detection, reproducibility proof (DoD 4)
- [ ] Phase 8 — GitHub Actions CI/CD (DoD 5)
- [ ] Phase 9 — Teardown, zero cost (DoD 6)