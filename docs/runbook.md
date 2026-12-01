# Runbook

Commands for Windows PowerShell, run from the repo root. Examples use `dev`; for prod, replace `dev` with `prod`.

## Sign in (every new terminal)
```powershell
aws login --profile lab --region ap-southeast-2
$env:AWS_PROFILE = "lab"                      # Terraform fallback: "lab-tf"
$env:AWS_REGION  = "ap-southeast-2"
aws sts get-caller-identity --query Account --output text      # 283391396849
```

## Build the package
Terraform needs the zip for **every** plan, including destroy.
```powershell
cd src\ProductsApi
dotnet lambda package -c Release --framework net10.0 --function-architecture x86_64 -o ..\..\artifacts\products-api.zip
cd ..\..
```

## Change infrastructure
```powershell
terraform -chdir=infra/envs/dev plan -out tfplan     # review: stop on any unexpected destroy or replace
terraform -chdir=infra/envs/dev apply tfplan
```
Then smoke test. `No changes` means AWS matches the code, not that the code works.

Config changes (memory, timeout, env vars) update only `$LATEST`. [Release them](#release-latest).

## Smoke test
```powershell
$base = terraform -chdir=infra/envs/dev output -raw invoke_url
curl.exe -i "$base/health"                                                       # 200
curl.exe -i -X POST "$base/products" -H "Content-Type: application/json" --data "@tests/product.json"   # 201
$id  = "<id from the response>"
$key = aws ssm get-parameter --name /products-api/dev/Admin/ApiKey --with-decryption --query Parameter.Value --output text
curl.exe -i "$base/products/$id"                                                 # 200
curl.exe -i -X DELETE "$base/products/$id"                                       # 401
curl.exe -i -X DELETE "$base/products/$id" -H "X-Admin-Key: $key"                # 204
curl.exe -i "$base/debug/boom"                                                   # dev 500, prod 404
```

## Deploy code by hand
Use only when CI is unavailable.
```powershell
$fn = "products-api-dev-fn"
$v  = aws lambda update-function-code --function-name $fn --zip-file fileb://artifacts/products-api.zip --publish --query Version --output text
aws lambda wait published-version-active --function-name $fn --qualifier $v
aws lambda update-alias --function-name $fn --name live --function-version $v
```

## Release $LATEST
After a Terraform config change. Publishes whatever code `$LATEST` holds, so never right after a rollback.
```powershell
$fn = "products-api-dev-fn"
$v  = aws lambda publish-version --function-name $fn --query Version --output text
aws lambda update-alias --function-name $fn --name live --function-version $v
```

## Roll back
```powershell
$fn = "products-api-dev-fn"
aws lambda list-versions-by-function --function-name $fn --query "Versions[].[Version,LastModified]" --output text
aws lambda update-alias --function-name $fn --name live --function-version <previous>
```

## Create or recreate an environment
```powershell
terraform -chdir=infra/envs/dev init
terraform -chdir=infra/envs/dev plan -out tfplan     # new environment: 21 to add
terraform -chdir=infra/envs/dev apply tfplan
```
New API id, URL and admin key; empty table. Update the GitHub variables ([CI/CD setup](ci-cd.md#one-time-setup), step 3).

## Tear down
Build the package first. Data is lost.

**dev**
```powershell
terraform -chdir=infra/envs/dev plan -destroy -out tfplan     # 21 to destroy
terraform -chdir=infra/envs/dev apply tfplan
```

**prod** (two steps because of deletion protection)
1. Set `dynamodb_deletion_protection = false` in `infra/envs/prod/main.tf`.
2. `plan -out tfplan` → expect `2 to change` (table + same IAM policy) → `apply tfplan`.
3. `plan -destroy -out tfplan` → expect `21 to destroy` → `apply tfplan`.
4. Set it back to `true`. Never commit `false`.

Keep `infra/account` and `infra/bootstrap`: budget alert, OIDC provider, all state.
A table with PITR leaves a free system backup for 35 days.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `No valid credential sources found` / `session has expired` | [Sign in](#sign-in-every-new-terminal) |
| `filebase64sha256`: no such file | [Build the package](#build-the-package) |
| A Terraform change has no effect | `live` is on an old version: [release $LATEST](#release-latest) |
| `500`, execution log: `Invalid permissions on Lambda function` | Invoke permission must be on the alias (`qualifier` in `lambda.tf`) |
| `502` on every call | Lambda init failed: `/aws/lambda/products-api-<env>-fn` |
| `403 Missing Authentication Token` | Wrong path or stage |
| `429 Too Many Requests` | Throttled |
| `ResourceAlreadyExistsException` (log group) | `aws logs delete-log-group --log-group-name <name>`, plan again |

Request tracing and the full error table: [lab notes](lab-notes.md#observability). CI problems: [CI/CD](ci-cd.md#troubleshooting).
