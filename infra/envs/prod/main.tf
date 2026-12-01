module "products_api" {
  source = "../../modules/products-api"

  env             = "prod"
  lambda_zip_path = "${path.root}/../../../artifacts/products-api.zip"

  # Throttling: no real traffic yet, so the lowest values that still pass smoke tests
  # (see README -> Decisions)
  throttle_rate_limit  = 5
  throttle_burst_limit = 10

  # Data protection. Teardown is two-step: set protection to false + apply, then destroy.
  dynamodb_deletion_protection    = true
  dynamodb_point_in_time_recovery = true

  enable_failure_endpoint = false
  log_retention_days      = 30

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