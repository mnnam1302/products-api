module "products_api" {
  source = "../../modules/products-api"

  env             = "dev"
  lambda_zip_path = "${path.root}/../../../artifacts/products-api.zip"

  # Explicit per-environment decisions (see README → Decisions)
  throttle_rate_limit             = 10
  throttle_burst_limit            = 20
  dynamodb_deletion_protection    = false
  dynamodb_point_in_time_recovery = false
  enable_failure_endpoint         = true
  log_retention_days              = 7

  # CI/CD (Phase 8). Immutable subject format: owner@owner_id/repo@repo_id
  # (gh api repos/mnnam1302/products-api/actions/oidc/customization/sub)
  github_repository = "mnnam1302@127617029/products-api@1476666027"
}

output "invoke_url" { value = module.products_api.invoke_url }
output "api_id" { value = module.products_api.api_id }
output "function_name" { value = module.products_api.function_name }
output "table_name" { value = module.products_api.table_name }
output "admin_api_key_parameter" { value = module.products_api.admin_api_key_parameter }
output "ci_deploy_role_arn" { value = module.products_api.ci_deploy_role_arn }
output "live_alias_name" { value = module.products_api.live_alias_name }