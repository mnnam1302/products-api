locals {
  budget_alert_emails = ["mnnam.khtn@gmail.com"]
}

# --- API Gateway: account-level CloudWatch logging (singleton per account + region) ---

resource "aws_iam_role" "apigw_cloudwatch" {
  name        = "apigw-account-cloudwatch-role"
  description = "Allows API Gateway to push logs to CloudWatch Logs."
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = ""
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "apigateway.amazonaws.com" }
    }]
  })

  lifecycle { prevent_destroy = true } # shared by every REST API in the region
}

resource "aws_iam_role_policy_attachment" "apigw_cloudwatch" {
  role       = aws_iam_role.apigw_cloudwatch.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonAPIGatewayPushToCloudWatchLogs"
}

resource "aws_api_gateway_account" "this" {
  cloudwatch_role_arn = aws_iam_role.apigw_cloudwatch.arn

  depends_on = [aws_iam_role_policy_attachment.apigw_cloudwatch] # role must have its policy before API Gateway uses it
}

# --- Cost guardrail ---

resource "aws_budgets_budget" "lab_guardrail" {
  name              = "lab-monthly-guardrail"
  budget_type       = "COST"
  limit_amount      = "5.0"
  limit_unit        = "USD"
  time_unit         = "MONTHLY"
  time_period_start = "2026-11-01_00:00"
  time_period_end   = "2087-06-15_00:00"
  metrics           = ["UnblendedCost"]

  # Count charges BEFORE credits/refunds, so alerts fire while Free plan credits are being consumed.
  filter_expression {
    not {
      dimensions {
        key    = "RECORD_TYPE"
        values = ["Credit", "Refund"]
      }
    }
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    notification_type          = "ACTUAL"
    threshold                  = 20
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = local.budget_alert_emails
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    notification_type          = "ACTUAL"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = local.budget_alert_emails
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    notification_type          = "FORECASTED"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = local.budget_alert_emails
  }

  lifecycle { prevent_destroy = true }
}

# --- CI: trust GitHub Actions' OIDC tokens (one per account) ---

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]

  lifecycle { prevent_destroy = true }
}

output "github_oidc_provider_arn" {
  value = aws_iam_openid_connect_provider.github.arn
}