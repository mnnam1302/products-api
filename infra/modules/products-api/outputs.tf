output "invoke_url" {
  value = aws_api_gateway_stage.this.invoke_url
}

output "api_id" {
  value = aws_api_gateway_rest_api.this.id
}

output "function_name" {
  value = aws_lambda_function.this.function_name
}

output "table_name" {
  value = aws_dynamodb_table.products.name
}

output "lambda_log_group" {
  value = aws_cloudwatch_log_group.lambda.name
}

output "api_access_log_group" {
  value = aws_cloudwatch_log_group.api_access.name
}

output "admin_api_key_parameter" {
  value       = aws_ssm_parameter.admin_api_key.name
  description = "Read with: aws ssm get-parameter --name <this> --with-decryption"
}

output "ci_deploy_role_arn" {
  value = aws_iam_role.ci_deploy.arn
}

output "live_alias_name" {
  value = aws_lambda_alias.live.name
}