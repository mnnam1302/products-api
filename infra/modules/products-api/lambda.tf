resource "aws_lambda_function" "this" {
  function_name = local.function_name
  role          = aws_iam_role.lambda.arn
  runtime       = "dotnet10"
  handler       = "ProductsApi" # executable assembly: ASP.NET Core does the routing
  architectures = [var.lambda_architecture]
  memory_size   = var.lambda_memory_mb
  timeout       = var.lambda_timeout_seconds
  publish       = true # numbered versions for the "live" alias

  # Initial artifact only. After creation, CI owns code deployments (Phase 8).
  filename         = var.lambda_zip_path
  source_code_hash = filebase64sha256(var.lambda_zip_path)

  environment {
    variables = {
      Products__TableName             = aws_dynamodb_table.products.name
      ParameterStorePath              = local.ssm_path
      Features__EnableFailureEndpoint = tostring(var.enable_failure_endpoint)
    }
  }

  logging_config {
    log_format            = "JSON"
    application_log_level = "INFO"
    system_log_level      = "INFO"
    log_group             = aws_cloudwatch_log_group.lambda.name
  }

  lifecycle {
    ignore_changes = [filename, source_code_hash] # code deploys must not show up as infra drift
  }

  # Permissions must exist before the first invocation, or INIT fails.
  depends_on = [aws_iam_role_policy.write_own_logs, aws_iam_role_policy.data_access]
}

# Stable name that API Gateway calls. CI moves it between immutable versions.
resource "aws_lambda_alias" "live" {
  name             = "live"
  function_name    = aws_lambda_function.this.function_name
  function_version = aws_lambda_function.this.version # initial target only; CI moves it afterwards

  lifecycle {
    ignore_changes = [function_version, description] # CI owns which version is live and records the release in description
  }
}

# The second IAM direction: WHO may invoke this function. The console did this silently in Phase 3.
resource "aws_lambda_permission" "api_gateway" {
  statement_id  = "AllowInvokeFromThisApiStage"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  qualifier     = aws_lambda_alias.live.name # API Gateway calls the alias, so grant on the alias
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.this.execution_arn}/${var.env}/*" # this API, this stage only
}