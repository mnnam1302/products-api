# products-api — AWS Lambda + API Gateway lab

ASP.NET Core Minimal API (.NET 10) on AWS Lambda behind API Gateway (REST), with DynamoDB and Parameter Store.
All infrastructure is Terraform.

Decisions, runbooks, measurements and learnings: [docs/lab-notes.md](docs/lab-notes.md).

## Current status (2026-12-01)

**Paused before Phase 8.** `dev` and `prod` are destroyed to avoid cost and public exposure.

| Stack | Path | State file in S3 | Status |
|---|---|---|---|
| bootstrap | `infra/bootstrap` | local file | ✅ Running: state bucket `tfstate-283391396849-apse2` |
| account | `infra/account` | `account/terraform.tfstate` | ✅ Running: budget, API Gateway log role and account setting |
| dev | `infra/envs/dev` | `products-api/dev/terraform.tfstate` | ⛔ Destroyed (rebuild: 18 resources) |
| prod | `infra/envs/prod` | `products-api/prod/terraform.tfstate` | ⛔ Destroyed (rebuild: 18 resources) |

- **Cost:** what remains should cost about $0. A free backup of the old prod table expires on 2027-01-05.
- **Free plan:** $198.95 credit left, expires **2027-05-20**. AWS closes expired Free plan accounts unless upgraded (check the Billing console).
- ⚠️ **Back up `infra/bootstrap/terraform.tfstate`.** It is git-ignored and exists only on your machine.

## Prerequisites

| Tool | Version / install |
|---|---|
| .NET SDK | 10 or later, with the ASP.NET Core 10 runtime |
| Lambda tools | `dotnet tool install -g Amazon.Lambda.Tools` |
| AWS CLI | v2 with `aws login` support |
| Terraform | `>= 1.11, < 2.0` (last used: 1.17.2) |
| Shell | Windows PowerShell, from the repo root |

## Run locally (no AWS)

```powershell
dotnet run --project src/ProductsApi          # http://localhost:5000
curl.exe -i http://localhost:5000/health      # run in a second terminal
```
Data is in memory, `/debug/boom` is on, and the admin key is `local-dev-key`.

## Quick start on AWS

### 1. Sign in
```powershell
aws login --profile lab --region ap-southeast-2
$env:AWS_PROFILE = "lab"                      # fallback for Terraform: "lab-tf"
$env:AWS_REGION  = "ap-southeast-2"
aws sts get-caller-identity --query Account --output text      # 283391396849
aws freetier get-account-plan-state --region us-east-1         # ACTIVE
```

### 2. Check the shared stack
```powershell
terraform -chdir=infra/account init
terraform -chdir=infra/account plan                            # No changes
```

### 3. Build the package
Required before **every** `plan`, including destroy.
```powershell
cd src\ProductsApi
dotnet lambda package -c Release --framework net10.0 --function-architecture x86_64 -o ..\..\artifacts\products-api.zip
cd ..\..
```

### 4. Create dev
```powershell
terraform -chdir=infra/envs/dev init
terraform -chdir=infra/envs/dev plan -out tfplan               # 18 to add, 0 to change, 0 to destroy
terraform -chdir=infra/envs/dev apply tfplan
```
The API id, URL and admin key are new each time, and the table starts empty.

### 5. Smoke test
```powershell
$base = terraform -chdir=infra/envs/dev output -raw invoke_url
curl.exe -i "$base/health"                                     # 200
curl.exe -i -X POST "$base/products" -H "Content-Type: application/json" --data "@tests/product.json"   # 201
$id  = "<id from the response>"
$key = aws ssm get-parameter --name /products-api/dev/Admin/ApiKey --with-decryption --query Parameter.Value --output text
curl.exe -i "$base/products/$id"                               # 200
curl.exe -i -X DELETE "$base/products/$id"                     # 401
curl.exe -i -X DELETE "$base/products/$id" -H "X-Admin-Key: $key"   # 204
curl.exe -i "$base/debug/boom"                                 # 500
```

### 6. Create prod (only when needed)
Repeat steps 4 and 5 with `envs/prod` and `/products-api/prod/`. In prod, `/debug/boom` returns **404**.

## Daily work

**Change infrastructure:** edit `.tf` → `plan -out tfplan` → review → `apply tfplan`.

**Deploy code only** (Terraform ignores code changes):
```powershell
# build the package first (step 3)
aws lambda update-function-code --function-name products-api-dev-fn --zip-file fileb://artifacts/products-api.zip --query CodeSha256
aws lambda wait function-updated --function-name products-api-dev-fn
```

**Rules**
- Never run a bare `terraform apply`. Stop on any unexpected destroy or replace.
- Change resources through code, not the console.
- Credentials come from `$env:AWS_PROFILE`, never from `.tf` files.
- Never commit `*.tfstate`, `tfplan` or `.terraform/`. Always commit `.terraform.lock.hcl`.

## Tear down

Build the package first (step 3). Data is lost.

**dev**
```powershell
terraform -chdir=infra/envs/dev plan -destroy -out tfplan      # 18 to destroy
terraform -chdir=infra/envs/dev apply tfplan
```

**prod** (deletion protection needs two steps)
1. In `infra/envs/prod/main.tf`, set `dynamodb_deletion_protection = false`.
2. Disable protection:
   ```powershell
   terraform -chdir=infra/envs/prod plan -out tfplan           # 0 to add, 2 to change (table + same IAM policy), 0 to destroy
   terraform -chdir=infra/envs/prod apply tfplan
   ```
3. Destroy:
   ```powershell
   terraform -chdir=infra/envs/prod plan -destroy -out tfplan  # 18 to destroy
   terraform -chdir=infra/envs/prod apply tfplan
   ```
4. Set the value back to `true`. Never commit `false`.

Keep `account` and `bootstrap`: they hold the budget alert and all state.

## Architecture

```
client ─HTTPS─► API Gateway REST (stage <env>, /{proxy+} ANY, throttling)
                  ├─ access log    ─► /aws/apigateway/products-api-<env>-access
                  ├─ execution log ─► API-Gateway-Execution-Logs_<api-id>/<env>
                  └─ AWS_PROXY ─► Lambda products-api-<env>-fn (dotnet10, x86_64, 512 MB, 10 s)
                                    ├─ config at init ─► Parameter Store /products-api/<env>/
                                    ├─ JSON logs      ─► /aws/lambda/products-api-<env>-fn
                                    └─ data           ─► DynamoDB products-api-<env>-products
```

| Setting | dev | prod |
|---|---|---|
| Throttle rate / burst | 10 / 20 | 5 / 10 |
| DynamoDB deletion protection + PITR | Off | On |
| Log retention | 7 days | 30 days |
| `/debug/boom` | On | Off |

## Configuration

| Key | Source |
|---|---|
| `Products__TableName` | Lambda env var, set by Terraform (empty locally → in memory) |
| `ParameterStorePath` | Lambda env var, set by Terraform |
| `Features__EnableFailureEndpoint` | Lambda env var, set by Terraform |
| `Products:MaxPageSize` | Parameter Store (String) |
| `Admin:ApiKey` | Parameter Store (SecureString), generated by Terraform, not stored in state |

Parameters load once at Lambda init. To rotate the admin key, increase `admin_api_key_version`.

## Repository layout

| Path | Purpose |
|---|---|
| `src/ProductsApi/` | `Program.cs` (endpoints), `Observability.cs` (logging), `Models/`, `Repositories/` |
| `infra/modules/products-api/` | Service module used by both environments |
| `infra/envs/dev`, `infra/envs/prod` | One root module and one state per environment |
| `infra/account`, `infra/bootstrap` | Shared account resources, state bucket |
| `infra/scripts/` | One-off console teardown (already used) |
| `tests/`, `events/` | HTTP request bodies, Lambda event payloads |
| `docs/` | Lab notes |
| `artifacts/` | Build output (git-ignored) |

Names are `products-api-<env>-*`. Tags come from `default_tags`: `Project`, `Env`, `Owner`, `ManagedBy`, `Stack`.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `No valid credential sources found` | Run step 1 again in this terminal |
| `filebase64sha256` fails: no such file | Build the package (step 3) |
| `ResourceAlreadyExistsException` for a log group | `aws logs delete-log-group --log-group-name <name>`, then plan again |
| `403 Missing Authentication Token` | Wrong path or stage |
| `429 Too Many Requests` | Throttling: slow down |
| `502` on every call | Lambda init failed: check `/aws/lambda/products-api-<env>-fn` |

Request tracing and the full error table: [docs/lab-notes.md](docs/lab-notes.md).

## Progress

- [x] Phases 0–6: guardrails, API, Lambda, API Gateway, logging, throttling, DynamoDB (console)
- [x] Phase 7: Terraform (state, account import, module, dev and prod, drift, reproducibility)
- [ ] **Phase 8: GitHub Actions CI/CD** ← next
- [ ] Phase 9: full teardown (`account`, `bootstrap`)

### Starting Phase 8
1. Run the quick start (create prod too if the pipeline deploys to it).
2. First change: limit the product `name` length. The anonymous `POST` accepts very large items, which is a cost risk.
3. Use GitHub OIDC to assume an AWS role. Store no access keys.
4. Build the package before any `terraform plan` in CI.
5. In each env folder, add Linux hashes: `terraform providers lock -platform=windows_amd64 -platform=linux_amd64`.
6. CI deploys code with `update-function-code`; Terraform keeps owning infrastructure.
