# CI/CD

GitHub Actions builds the API once and releases it to dev, then prod.
Terraform is **not** run by the pipeline; infrastructure changes are applied by hand ([runbook](runbook.md)).

Files: [deploy.yml](../.github/workflows/deploy.yml) (workflow) · [deploy-lambda.sh](../.github/scripts/deploy-lambda.sh) (release script)

## When it runs

| Event | Jobs | Result |
|---|---|---|
| Pull request to `master` | build | Package checked, nothing deployed |
| Push to `master` | build → dev → prod | Released to both environments |
| Manual (`gh workflow run deploy.yml --ref master`) | build → dev → prod | Same as push |

Only changes under `src/**` or the two pipeline files trigger it. Infra and docs changes do not.

## Pipeline

```mermaid
flowchart LR
  B["build<br/>zip + checksum"] --> D["deploy-dev<br/>environment: dev"]
  D --> P["deploy-prod<br/>environment: prod"]
  B -. "artifact lambda-package<br/>(kept 7 days)" .-> D
  B -.-> P
```

| Job | Steps |
|---|---|
| `build` | .NET 10 → restore, build (Release) → `dotnet lambda package` → SHA-256 to job summary → upload artifact |
| `deploy-dev`, `deploy-prod` | Download the **same** artifact → sign in to AWS (OIDC) → print identity → run `deploy-lambda.sh` |

- **Build once, promote:** prod gets the exact zip that passed dev.
- **Order:** prod runs only if dev succeeded.
- **One at a time:** runs on the same branch queue and are never cancelled midway. A newer waiting run replaces an older waiting one.
- **Re-runs:** the artifact expires after 7 days; after that, start a new run.

## How a release works

Lambda keeps three things apart:

| Name | What it is |
|---|---|
| `$LATEST` | Editable draft of code and configuration |
| Version `N` | Frozen copy of `$LATEST` at publish time. Never changes |
| Alias `live` | Pointer to one version. **API Gateway always calls `live`** |

`deploy-lambda.sh` (inputs: `FUNCTION_NAME`, `INVOKE_URL`, `ZIP_PATH`):

| # | Step | If it fails |
|---|---|---|
| 1 | Read the version `live` points to (rollback target) | Stop. Nothing changed |
| 2 | Upload the zip and publish a new version | Stop. Users unaffected |
| 3 | Move `live` to the new version (description: run id + commit) | Stop. Users unaffected |
| 4 | Call `GET /health` up to 5 times, 5 s apart | Go to 5 |
| 5 | Move `live` back to the previous version, fail the job | Users back on the old version |

The job summary shows previous version, new version and commit.

**Limits** (see [open items](#open-items)):
- The smoke test runs **after** `live` moves, so users can hit a bad version for up to ~25 s.
- After a rollback, `$LATEST` still holds the bad code. Deploy a good build before any manual publish.

## How GitHub signs in to AWS

No access keys are stored. Each run gets temporary credentials:

```mermaid
sequenceDiagram
  participant J as Job (environment: dev)
  participant G as GitHub OIDC
  participant S as AWS STS
  J->>G: request token
  G-->>J: token (sub = repo:...:environment:dev)
  J->>S: AssumeRoleWithWebIdentity(products-api-dev-ci-deploy, token)
  S->>S: check issuer, aud, sub
  S-->>J: credentials, 1 hour max
```

| Guard | Where |
|---|---|
| Only GitHub tokens are trusted | OIDC provider, `infra/account/main.tf` |
| Only this repo **and** this environment | Role trust policy, `infra/modules/products-api/ci.tf` |
| Only `master` can use the environments | GitHub environment branch rule |
| Only this function: update code, publish, read and move its alias | Role policy, `ci.tf` |
| Jobs get `id-token: write` only where needed | `deploy.yml` |

This repo uses GitHub's **immutable subject** format, so the `sub` the role must trust is
`repo:mnnam1302@127617029/products-api@1476666027:environment:<env>` (`github_repository` in each env `main.tf`).
Check the current format with:
```powershell
gh api repos/mnnam1302/products-api/actions/oidc/customization/sub
```

## One-time setup

1. **AWS:** apply `infra/account` (OIDC provider), then `infra/envs/dev` and `infra/envs/prod` (CI roles).
2. **GitHub → Settings → Environments:** create `dev` and `prod`, deployment branches = `master` only.
   For `prod`, add yourself as a required reviewer.
3. **Environment variables** (from Terraform outputs, run in the repo root after `aws login`):
   ```powershell
   foreach ($e in "dev", "prod") {
     $tf = "infra/envs/$e"
     gh variable set AWS_REGION    --env $e --body ap-southeast-2
     gh variable set AWS_ROLE_ARN  --env $e --body (terraform -chdir=$tf output -raw ci_deploy_role_arn)
     gh variable set FUNCTION_NAME --env $e --body (terraform -chdir=$tf output -raw function_name)
     gh variable set INVOKE_URL    --env $e --body (terraform -chdir=$tf output -raw invoke_url)
   }
   ```
   Re-run this after recreating an environment: its URL changes.

## Day to day

| Task | Command |
|---|---|
| Release | Merge or push to `master` |
| Release without a code change | `gh workflow run deploy.yml --ref master` |
| Follow a run | `gh run watch` |
| See what is live | `aws lambda get-alias --function-name products-api-prod-fn --name live --query "[FunctionVersion,Description]"` |
| Roll back by hand | [runbook → Roll back](runbook.md#roll-back) |

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | Token `sub` ≠ trust policy | Compare with the `gh api` command above, fix `github_repository`, apply |
| `Branch "x" is not allowed to deploy` | Run started from another branch | Run from `master` |
| `Credentials could not be loaded` | Job lacks `id-token: write` | Add it to the job's `permissions` |
| `AccessDeniedException` on a Lambda call | Action missing from the CI role | Add it in `ci.tf`, apply |
| Smoke test fails, `live` rolled back | New version broken, or `INVOKE_URL` stale | Check Lambda logs; refresh variables (setup step 3) |
| Re-run fails: artifact not found | Artifact older than 7 days | Start a new run |

## Open items

Fix before the first push to `master`:

- [x] Apply the immutable-subject trust policy and `lambda:InvokeFunction` (applied 2026-12-02; first run had failed at sign-in).
- [x] Terraform ignores the alias `description` that CI writes (otherwise every plan after a deploy shows a change).
- [ ] Test the new version **before** moving `live` (`aws lambda invoke` with `events/health.json`); add `curl --max-time`.
- [ ] Limit the product `name` length in `Program.cs`: the API is anonymous and public.
- [ ] Concurrency per deploy job, so a prod run waiting for approval does not block dev.
- [ ] Pin `Amazon.Lambda.Tools` and actions (commit SHAs); add `.gitattributes` (`*.sh text eol=lf`).
- [ ] Required reviewer on `prod`.
- [ ] Add a test project and run it in `build`.
