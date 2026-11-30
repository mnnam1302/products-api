resource "aws_dynamodb_table" "products" {
  name                        = "${local.prefix}-products"
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "id"
  deletion_protection_enabled = var.dynamodb_deletion_protection

  attribute {
    name = "id"
    type = "S"
  }

  point_in_time_recovery {
    enabled = var.dynamodb_point_in_time_recovery
  }
}

resource "aws_ssm_parameter" "max_page_size" {
  name  = "${local.ssm_path}Products/MaxPageSize"
  type  = "String"
  value = tostring(var.max_page_size)
}

# Generated during plan/apply, never written to plan or state.
ephemeral "random_password" "admin_api_key" {
  length  = 48
  special = false # header-safe
}

resource "aws_ssm_parameter" "admin_api_key" {
  name             = "${local.ssm_path}Admin/ApiKey"
  type             = "SecureString" # encrypted with alias/aws/ssm
  value_wo         = ephemeral.random_password.admin_api_key.result
  value_wo_version = var.admin_api_key_version # bump to rotate
}