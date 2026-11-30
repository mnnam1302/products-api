data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  prefix        = "${var.name}-${var.env}" # products-api-dev
  function_name = "${local.prefix}-fn"
  ssm_path      = "/${var.name}/${var.env}/" # /products-api/dev/
  ssm_path_arn  = "arn:aws:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter/${var.name}/${var.env}"
}