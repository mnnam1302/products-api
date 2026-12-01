# products-api

ASP.NET Core Minimal API (.NET 10) on AWS Lambda behind API Gateway (REST), storing data in DynamoDB.
Terraform owns the infrastructure; GitHub Actions releases the code.

## Status (2026-12-02)

**Paused in Phase 8.** The pipeline deployed dev and prod once (run 46707919103), then both were destroyed to save cost.
Remaining work: [open items](docs/ci-cd.md#open-items).

| Stack | Path | Resources | Status |
|---|---|---|---|
| bootstrap | `infra/bootstrap` | 6 | ✅ Terraform state bucket (local state) |
| account | `infra/account` | 5 | ✅ Budget, API Gateway logging, GitHub OIDC |
| dev | `infra/envs/dev` | 0 of 21 | ⛔ Destroyed |
| prod | `infra/envs/prod` | 0 of 21 | ⛔ Destroyed |

**To resume:** [recreate](docs/runbook.md#create-or-recreate-an-environment) dev and prod, then refresh the GitHub
variables ([CI/CD setup](docs/ci-cd.md#one-time-setup), step 3): the URLs change.
Until then, a push that changes `src/**` starts a pipeline that fails at deploy.

- ⚠️ Back up `infra/bootstrap/terraform.tfstate`: it exists only on this machine.
- Free system backups of the prod table expire 2027-01-05 and 2027-01-06 (no cost).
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
