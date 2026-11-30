# products-api — AWS Lambda + API Gateway lab

ASP.NET Core Minimal API (.NET 10) on AWS Lambda (managed runtime `dotnet10`), exposed through
API Gateway (REST, Lambda proxy integration), persisting to DynamoDB, configured via Parameter Store.
Built by hand in the console (Phases 0–6), rebuilt as code with Terraform (Phase 7).

> **Current state (2026-12-01):** the dev service is fully Terraform-managed (`infra/envs/dev`, 18 resources).
> The console build was torn down on 2026-11-30 (old API `hhztkkywrf` no longer exists).
> Account-level resources were imported into Terraform (`infra/account`).

## Environment
| Item | Value |
|---|---|
| Account | 283391396849 (Free plan, Builder ID login) |
| Region | ap-southeast-2 (Sydney) |
| CLI / Terraform profile | `lab` (`aws login --profile lab --region ap-southeast-2`); `lab-tf` = credential_process fallback for Terraform |
| Invoke URL (dev) | https://dsq86aahcl.execute-api.ap-southeast-2.amazonaws.com/dev (`terraform -chdir=infra/envs/dev output -raw invoke_url`) |

## Architecture (dev, Terraform-managed)
```
curl ──HTTPS──► API Gateway REST (Regional) dsq86aahcl, stage dev, /{proxy+} ANY, throttle 10/20
                  │  access log ──► /aws/apigateway/products-api-dev-access
                  │  execution log (ERROR) ──► API-Gateway-Execution-Logs_dsq86aahcl/dev
                  └─ AWS_PROXY (POST) ──► Lambda products-api-dev-fn (handler: ProductsApi)
                                      │  init: GetParametersByPath /products-api/dev/ ──► Parameter Store (KMS aws/ssm)
                                      │  JSON logs ──► /aws/lambda/products-api-dev-fn
                                      └─ requests ──► DynamoDB products-api-dev-products (on-demand, PK id)
```

## Infrastructure as Code (Terraform)
| Stack | Path | State | Contains |
|---|---|---|---|
| bootstrap | `infra/bootstrap` | **local**, git-ignored | S3 state bucket `tfstate-283391396849-apse2` (versioned, AES256, TLS-only, private, 90-day noncurrent expiry, prevent_destroy) |
| account | `infra/account` | `s3://tfstate-283391396849-apse2/account/terraform.tfstate` | Budget, API Gateway CloudWatch role + policy attachment, API Gateway account setting (**imported** from console) |
| products-api dev | `infra/envs/dev` → module `infra/modules/products-api` | `…/products-api/dev/terraform.tfstate` | 18 resources: REST API (dsq86aahcl) + resource/method/integration/deployment/stage/method settings, Lambda + permission, role + 2 inline policies, DynamoDB table, 2 SSM parameters, 3 log groups |
| products-api prod | `infra/envs/prod` | `…/products-api/prod/terraform.tfstate` | _Phase 7C_ |

Versions: Terraform `>= 1.11, < 2.0` (write-only args, ephemeral resources) · AWS provider `~> 6.0` · random `~> 3.7` · `.terraform.lock.hcl` committed.
Guardrails: `allowed_account_ids` · `default_tags` (Project, Env, Owner, ManagedBy=terraform, Stack) · `prevent_destroy` on state bucket, budget, shared role · DynamoDB `deletion_protection_enabled` per env · S3 native locking (`use_lockfile`).

### Module `infra/modules/products-api`
| File | Contains |
|---|---|
| `versions.tf` | Required providers (aws, random) |
| `variables.tf` | Inputs. Safety-relevant ones have **no defaults**: throttling, deletion protection, PITR, failure endpoint |
| `locals.tf` | Naming rules (`products-api-<env>-*`, `/products-api/<env>/`) |
| `logs.tf` | 3 log groups with retention (Lambda, API access, API execution pre-created) |
| `iam.tf` | Execution role + `write-own-logs` + `products-data-access` (ARNs by reference) |
| `data.tf` | DynamoDB table, SSM `MaxPageSize`, SSM `Admin/ApiKey` (ephemeral random_password → `value_wo`) |
| `lambda.tf` | Function (`ignore_changes` on code) + invoke permission scoped to `<api>/<stage>/*` |
| `api.tf` | REST API, `{proxy+}` ANY, AWS_PROXY (POST), deployment (triggers + create_before_destroy), stage + access log, method settings |
| `outputs.tf` | invoke_url, api_id, function_name, table_name, log groups, admin key parameter name |

### Rules
- `terraform plan -out tfplan` → review → `terraform apply tfplan` (never a bare `apply`).
- Import plans must show **0 destroy / 0 replace**; after apply, `terraform plan` must show **No changes**.
- Import blocks are migration code: remove after a clean apply; history lives in Git + this README.
- `(known after apply)` hides final ARNs in IAM policies → verify policies after the first apply.
- Credentials via `$env:AWS_PROFILE` only — never in `.tf` files. Never commit `*.tfstate`, `tfplan`, `.terraform/`.
- Terraform owns infrastructure; code is deployed with `update-function-code` (CI in Phase 8) and must never show up as drift.

### Run
```powershell
$env:AWS_PROFILE = "lab"            # or "lab-tf"

# Build the initial artifact first (filebase64sha256 needs the zip on every plan)
cd src/ProductsApi
dotnet lambda package -c Release --framework net10.0 --function-architecture x86_64 -o ..\..\artifacts\products-api.zip
cd ..\..

terraform -chdir=infra/envs/dev init
terraform -chdir=infra/envs/dev plan -out tfplan
terraform -chdir=infra/envs/dev apply tfplan
terraform -chdir=infra/envs/dev output
```

## AWS resources
### Shared / account-level (Terraform)
| Resource | Name | Stack | Notes |
|---|---|---|---|
| S3 bucket | tfstate-283391396849-apse2 | bootstrap | Terraform state for all stacks |
| Budget | lab-monthly-guardrail | account | $5/month, metric UnblendedCost, **excludes Credit + Refund**, alerts 20% / 100% actual + 100% forecast |
| IAM role | apigw-account-cloudwatch-role | account | Trust: apigateway.amazonaws.com; AmazonAPIGatewayPushToCloudWatchLogs. **Shared** by all REST APIs in the region |
| API Gateway account setting | cloudwatchRoleArn | account | Singleton per account + region → lives only in the account stack |

### products-api dev (Terraform, `infra/envs/dev`)
| Resource | Name | Notes |
|---|---|---|
| REST API + stage | products-api-dev-api (dsq86aahcl), stage `dev` | Regional; access logs ON; execution logs ERROR; data trace OFF; throttle 10/20 |
| Lambda | products-api-dev-fn | dotnet10, x86_64, 512 MB, 10 s, JSON logs (app INFO / system INFO), env: table name, SSM path, failure endpoint `true` |
| Lambda permission | AllowInvokeFromThisApiStage | `arn:aws:execute-api:…:dsq86aahcl/dev/*` |
| IAM role | products-api-dev-role | Inline: `write-own-logs` (own log group), `products-data-access` (5 DynamoDB actions on 1 table + SSM path) |
| DynamoDB table | products-api-dev-products | On-demand, PK `id` (S), deletion protection OFF, PITR OFF (dev) |
| SSM parameters | /products-api/dev/Products/MaxPageSize (String), /products-api/dev/Admin/ApiKey (SecureString) | Admin key generated by Terraform, **not stored in state**; rotate by bumping `admin_api_key_version` |
| Log groups | /aws/lambda/products-api-dev-fn, /aws/apigateway/products-api-dev-access, API-Gateway-Execution-Logs_dsq86aahcl/dev | 7 days, STANDARD |

### History
- 2026-11-30: console build torn down (`infra/scripts/teardown-console-dev.ps1`); account resources imported (import blocks removed after apply).
- 2026-12-01: dev service rebuilt from code (`Plan: 18 to add`), all regression tests passed.
- Logs Insights saved queries (folder `products-api`) kept; log group names unchanged.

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
| `infra/bootstrap`, `infra/account` | State bucket, account-level resources |
| `infra/modules/products-api` | Service module |
| `infra/envs/dev` (`prod` in 7C) | One root module + one state per environment |
| `infra/scripts/` | Operational scripts (console teardown) |
| `artifacts/` | Build output, git-ignored |

## Configuration
| Key | Source | Example | Why there |
|---|---|---|---|
| `Products:TableName` | Lambda env var `Products__TableName` (set by Terraform) | products-api-dev-products | Infra wiring, not secret |
| `ParameterStorePath` | Lambda env var (set by Terraform) | /products-api/dev/ | Where the app's config lives |
| `Features:EnableFailureEndpoint` | Lambda env var (set by Terraform) | true (dev only) | Feature flag |
| `Products:MaxPageSize` | Parameter Store (String) | 50 | Tunable without code change |
| `Admin:ApiKey` | Parameter Store (SecureString) | *** | Secret: encrypted, IAM-scoped, never in env vars or Terraform state (`value_wo`) |

Local dev: no `Products:TableName` → in-memory repository; `$env:Admin__ApiKey = "local-dev-key"`.
Parameters load once at init; changes reach warm environments only after they recycle.

## Build, deploy code, test
```powershell
# Build
cd src/ProductsApi
dotnet lambda package -c Release --framework net10.0 --function-architecture x86_64 -o ..\..\artifacts\products-api.zip
cd ..\..

# Deploy code only (infra unchanged; terraform plan stays "No changes")
aws lambda update-function-code --function-name products-api-dev-fn --zip-file fileb://artifacts/products-api.zip --query CodeSha256
aws lambda wait function-updated --function-name products-api-dev-fn

# Test
$base = terraform -chdir=infra/envs/dev output -raw invoke_url
curl.exe -i "$base/health"                                                                   # 200 (contract: CI smoke tests, monitors)
curl.exe -i -X POST "$base/products" -H "Content-Type: application/json" --data "@tests/product.json"
curl.exe -i "$base/debug/boom"                                                               # 500 (dev only)
$key = aws ssm get-parameter --name /products-api/dev/Admin/ApiKey --with-decryption --query Parameter.Value --output text
curl.exe -i -X DELETE "$base/products/<id>" -H "X-Admin-Key: $key"                          # 204; without header 401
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
- Evidence (7B): 429s are rejected at the gateway in ~1 ms, never reach Lambda. Throttling is best-effort and depends on
  the real arrival rate → not an exact quota. Exact per-IP limits → WAF rate-based rules; exact per-client quotas → app logic.
- Revisit with real traffic, per-client needs, or new downstreams.

### State: DynamoDB (not in-memory, not RDS)
In-memory is per execution environment (proved in Phase 3). RDS needs VPC (+ NAT/endpoints), connection management, idle cost.
DynamoDB: IAM auth, HTTPS API, no connection limits, pay per request. List = Scan (lab only → Query + pagination in prod).

### Configuration rule
Wiring → env var (set by IaC). Tunables + secrets → Parameter Store. Rotation → Secrets Manager.

### Secrets in Terraform
Admin key generated by `ephemeral "random_password"` and written via `value_wo` (write-only) → never in plan or state.
Rotation = increment `admin_api_key_version`.

### Terraform layout
Directory per environment (not workspaces) → separate state, backend and variables per env; no "wrong workspace" applies.
One module per deployable service, split into files by concern; no wrapper modules around single resources.
Safety-relevant inputs have no defaults → every environment decides explicitly.
Terraform owns infrastructure; CI owns Lambda code versions (Phase 8) → `ignore_changes` on function code.
Table protection via `deletion_protection_enabled` (variable, enforced by AWS for console/CLI/Terraform) instead of `prevent_destroy` (cannot be a variable).
Lab compromise: dev and prod share one account. Production: separate accounts, state buckets and deploy roles.

## Observability
### IDs map
| ID | Seen in | Created by | Search with |
|---|---|---|---|
| `x-amzn-RequestId` header | response | API Gateway | access log `requestId`; Lambda log `apiGatewayRequestId` |
| `x-amz-apigw-id` header | response | API Gateway | access log `extendedRequestId` |
| `lambdaRequestId` | access log | Lambda | Lambda log `requestId` |
| `X-Amzn-Trace-Id` (Root=1-...) | response | API Gateway | Lambda log `traceId` |
| `traceId` in ProblemDetails body (00-...) | response body | ASP.NET Core | **not logged** → support-ID fix pending (see Backlog) |

### Tracing runbook (failed request)
1. Get `x-amzn-RequestId` (header) + approximate time.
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

### Other saved queries
```
# Lambda log group: all failing requests
fields @timestamp, statusCode, method, path, apiGatewayRequestId
| filter level in ["Warning", "Error"] and ispresent(statusCode)
| sort @timestamp desc
```
```
# Lambda log group: cold starts
filter type = "platform.report" and ispresent(record.metrics.initDurationMs)
| stats count(*) as coldStarts, avg(record.metrics.initDurationMs) as avgInitMs, max(record.metrics.initDurationMs) as maxInitMs
```
```
# Access log group: real arrival rate vs throttled, per second
stats count(*) as requests, sum(status = "429") as throttled by bin(1s)
| sort @timestamp asc
```

### Logging cost decisions
| Setting | Choice | Why |
|---|---|---|
| Log retention | 7 days (dev) | Default is never expire |
| Access logs | ON | Only record of requests rejected before Lambda |
| Execution logs | ERROR only | INFO = many lines per request |
| Data tracing | OFF | Cost + PII risk |
| Detailed metrics | OFF | Billed per metric |
| Log class | STANDARD | IA has no subscription filters (New Relic forwarding) |

## Error source cheat sheet
| Response | Produced by | Usual cause |
|---|---|---|
| ProblemDetails JSON | App | Validation / not found / handled exception (a 404 ProblemDetails = route missing in the app, not the gateway) |
| 401 (DELETE) | App | Missing or wrong `X-Admin-Key` |
| 403 Missing Authentication Token | API Gateway | Wrong path or stage, or not deployed |
| 429 Too Many Requests | API Gateway | Throttling (`errorType = THROTTLED`, `lambdaRequestId "-"`, ~1 ms) |
| 500 with no Lambda log | API Gateway | Missing invoke permission, or `integration_http_method` not POST |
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

### Consistency check (8 GETs after 10 parallel POSTs)
| Build | Result |
|---|---|
| Phase 3 (in-memory) | different counts: ___ |
| Phase 7B (DynamoDB, Terraform, fresh table) | identical: 10 × 8 |

### Throttling evidence (7B, rate 10 / burst 20)
| Test | 200 | 429 | Note |
|---|---|---|---|
| 30 parallel | 30 | 0 | Arrivals spread over > 1 s → bucket (20) + refill (10/s) covered all |
| 100 parallel | 97 | 3 | 429s: errorType THROTTLED, lambdaRequestId "-", responseLatency 1 ms |

### Drill results
| Item | Phase 4 (console) | Phase 7B (Terraform) |
|---|---|---|
| x-amzn-RequestId | 327744fb-a4ae-4dc6-b9a9-9e7748c4bb01 | 0d04fa53-c50c-485d-9800-b194ea8079d4 |
| lambdaRequestId | d462ec13-c1c4-4437-b49a-53272a0c83d1 | 665bf941-08ec-4c8d-b071-7d00b5f64e7c |
| responseLatency / integrationLatency | 209 ms / 207 ms | 118 ms / 116 ms |
| Verdict | App error (integrationStatus 500, errorType "-") | Same; exception + stack trace found via apiGatewayRequestId |

## Learnings
### Lambda + API Gateway
- Handler `ProductsApi` = executable assembly; ASP.NET Core routing picks the endpoint, not Lambda.
- In-memory state is per execution environment → shared state must live outside (DynamoDB).
- Console auto-creates the Lambda invoke permission; Terraform needs `aws_lambda_permission`.
- API Gateway config needs a deployment; stage settings (logs, throttling) apply immediately.
- Init is billed; first-request JIT is part of user-visible cold start; never size from a few cold samples.
- Throttling is best-effort; 429s are cheap (~1 ms, no Lambda invocation) but limits are not exact quotas.
- `Location` header includes `/dev`? ___

### Code
- One JSON log producer only; `Amazon.Lambda.Core.LogLevel` vs `Microsoft.Extensions.Logging.LogLevel` → using alias.
- Repository interfaces that may do I/O must be async from day one.
- Create AWS SDK clients once (singleton), never per request → connection + credential reuse.
- Conditional writes = atomic existence checks, correct 404s. Required config fails fast at INIT.
- `/health` is a contract (CI smoke tests, monitors, load tests): removing it is a breaking change — the regression test caught it.

### Operations
- Pre-create log groups with retention; services otherwise create them as "Never expire".
- Tag-based inventories miss **global** resources (IAM) and anything left **untagged** (console products-api-dev-role had no tags).
- Teardown order matters: API before log groups (else API Gateway recreates its log group); IAM inline policies before role.

### Terraform (7A)
- One directory = one root module = one state. Bootstrap (local state, run once) is separate from everything else.
- `plan -generate-config-out` gives a **draft**: remove computed attributes (`id`, `arn`, `tags_all`…), defaults, per-resource `region`, duplicate tags; replace hard-coded IDs with references; add `prevent_destroy`.
- Remove `managed_policy_arns` / `inline_policy` from generated roles when policies are managed by separate resources (exclusive-management conflicts).
- Import blocks are migration code → remove after apply + clean plan.
- **IaC caught a hidden misconfiguration:** the budget had no credit/refund filter (console change hadn't saved); Terraform added `filter_expression`.
- AWS provider v6 has a per-resource `region` argument; don't hard-code it when it equals the provider region.

### Terraform (7B)
- `(known after apply)` hides final ARNs in IAM policies → verify policies after the first apply.
- Lambda integrations always use `integration_http_method = "POST"`; scope `aws_lambda_permission` to `${execution_arn}/<stage>/*`.
- Deployment `triggers` + `create_before_destroy` → route changes actually redeploy; triggers also order the deployment after the integration.
- Ownership split proven: `update-function-code` with a **new** hash (`WypX…` → `rYBV…`) → `terraform plan` still No changes. Testing with the same artifact proves nothing.
- Admin key via `ephemeral random_password` → `value_wo`: `terraform state pull` does not contain it.
- `prevent_destroy` cannot be a variable → use AWS-side `deletion_protection_enabled` per environment.

## Backlog / tech debt
- [ ] Support ID: add `requestId` (= x-amzn-RequestId) to ProblemDetails bodies.
- [ ] Remove `Microsoft.AspNetCore.OpenApi` if OpenAPI is not served in Lambda (fewer assemblies, faster cold start).
- [ ] Exclude `appsettings.Development.json` from the Lambda package.
- [ ] Phase 8: `filebase64sha256()` needs the zip on every plan → build before plan in CI, or move the initial artifact to S3.
- [ ] Phase 8: `<ContinuousIntegrationBuild>true</ContinuousIntegrationBuild>` for deterministic builds / normalized paths in stack traces.
- [ ] Measure Phase 6/7B cold start (Init + first request) and fill the table.
- [ ] Optional: set `log_group_class = "STANDARD"` explicitly in `logs.tf`.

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
- [x] Phase 7B — products-api module + dev environment (rebuilt from code, regression passed)
- [ ] Phase 7C — prod environment, drift detection, reproducibility proof (DoD 4)
- [ ] Phase 8 — GitHub Actions CI/CD (DoD 5)
- [ ] Phase 9 — Teardown, zero cost (DoD 6)