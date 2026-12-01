# products-api

ASP.NET Core Minimal API (.NET 10) on AWS Lambda behind API Gateway (REST), storing data in DynamoDB.
Terraform owns the infrastructure; GitHub Actions releases the code.

## Status (2026-12-02)

**Phase 8 (CI/CD) in progress.** The pipeline has not run yet: see [open items](docs/ci-cd.md#open-items).

| Stack | Path | Resources | URL |
|---|---|---|---|
| bootstrap | `infra/bootstrap` | 6 | Terraform state bucket (local state) |
| account | `infra/account` | 5 | Budget, API Gateway logging, GitHub OIDC |
| dev | `infra/envs/dev` | 21 | https://o4dl1juc60.execute-api.ap-southeast-2.amazonaws.com/dev |
| prod | `infra/envs/prod` | 21 | https://ei69o86u3b.execute-api.ap-southeast-2.amazonaws.com/prod |

- ⚠️ Don't share the URLs: `POST /products` is anonymous and has no size limit yet.
- ⚠️ Back up `infra/bootstrap/terraform.tfstate`: it exists only on this machine.
- Free plan: $198.71 credit, expires **2027-05-20**.

## Architecture

```
client ─► API Gateway (stage <env>) ─► alias "live" ─► Lambda version N ─► DynamoDB
               │                                           ├─► Parameter Store (config, admin key)
               └─► access + execution logs                 └─► JSON logs
```

| Owner | Owns |
|---|---|
| Terraform | All resources and their configuration |
| CI | Lambda code, new versions, which version `live` points to |

| Setting | dev | prod |
|---|---|---|
| Throttle rate / burst | 10 / 20 | 5 / 10 |
| Deletion protection + PITR | Off | On |
| Log retention | 7 days | 30 days |
| `/debug/boom` | On | Off |

## Quick start

**Prerequisites:** .NET 10 SDK, `dotnet tool install -g Amazon.Lambda.Tools`, AWS CLI v2, Terraform `>= 1.11, < 2.0`, `gh`.

**Locally** (in-memory data, admin key `local-dev-key`):
```powershell
dotnet run --project src/ProductsApi
curl.exe -i http://localhost:5000/health
```

**On AWS:** [sign in](docs/runbook.md#sign-in-every-new-terminal) → [build](docs/runbook.md#build-the-package) →
[create the environment](docs/runbook.md#create-or-recreate-an-environment) → [smoke test](docs/runbook.md#smoke-test).

**Release code:** push to `master`. See [CI/CD](docs/ci-cd.md).

## Rules

- `plan -out tfplan` → review → `apply tfplan`. Never a bare `apply`.
- Change AWS through code, not the console.
- Credentials come from `$env:AWS_PROFILE` or OIDC. Never in files.
- Never commit `*.tfstate`, `tfplan`, `.terraform/`. Always commit `.terraform.lock.hcl`.

## Documentation

| Doc | Read it to |
|---|---|
| [docs/ci-cd.md](docs/ci-cd.md) | Understand, set up or debug the pipeline |
| [docs/runbook.md](docs/runbook.md) | Deploy by hand, roll back, recreate or tear down, fix common errors |
| [docs/lab-notes.md](docs/lab-notes.md) | See decisions, tracing queries, measurements and learnings |

## Repository layout

| Path | Contents |
|---|---|
| `src/ProductsApi/` | API code |
| `infra/modules/products-api/` | Service module, used by both environments |
| `infra/envs/{dev,prod}/` | One root module and one state per environment |
| `infra/account/`, `infra/bootstrap/` | Account-wide resources, state bucket |
| `.github/` | Workflow and release script |
| `tests/`, `events/` | HTTP request bodies, Lambda test events |

## Progress

- [x] Phases 0–6: API, Lambda, API Gateway, logging, throttling, DynamoDB (console)
- [x] Phase 7: Terraform, dev and prod, drift and rebuild drills
- [ ] **Phase 8: CI/CD** ← [open items](docs/ci-cd.md#open-items)
- [ ] Phase 9: full teardown (remove `prevent_destroy` in `infra/account` first)
