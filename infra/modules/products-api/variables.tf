variable "env" {
  type        = string
  description = "Environment name. Used in resource names and as the API stage name."
  validation {
    condition     = contains(["dev", "prod"], var.env)
    error_message = "env must be \"dev\" or \"prod\"."
  }
}

variable "name" {
  type        = string
  default     = "products-api"
  description = "Service name prefix."
}

variable "lambda_zip_path" {
  type        = string
  description = "Path to the initial Lambda package. After creation, CI owns code deployments."
}

variable "lambda_architecture" {
  type    = string
  default = "x86_64"
  validation {
    condition     = contains(["x86_64", "arm64"], var.lambda_architecture)
    error_message = "lambda_architecture must be x86_64 or arm64 (and match the package)."
  }
}

variable "lambda_memory_mb" {
  type    = number
  default = 512
}

variable "lambda_timeout_seconds" {
  type    = number
  default = 10
  validation {
    condition     = var.lambda_timeout_seconds < 29
    error_message = "Keep the Lambda timeout below API Gateway's 29 s integration timeout."
  }
}

variable "log_retention_days" {
  type    = number
  default = 7
}

variable "execution_logging_level" {
  type    = string
  default = "ERROR"
  validation {
    condition     = contains(["OFF", "ERROR", "INFO"], var.execution_logging_level)
    error_message = "execution_logging_level must be OFF, ERROR or INFO."
  }
}

variable "max_page_size" {
  type    = number
  default = 50
}

variable "admin_api_key_version" {
  type        = number
  default     = 1
  description = "Increment to generate and store a new admin API key (rotation)."
}

# --- Safety-relevant: no defaults on purpose, every environment must decide explicitly ---

variable "throttle_rate_limit" {
  type        = number
  description = "Stage-wide steady-state requests per second (see README decision record)."
}

variable "throttle_burst_limit" {
  type        = number
  description = "Stage-wide burst capacity. Keep <= available Lambda concurrency."
}

variable "dynamodb_deletion_protection" {
  type        = bool
  description = "Blocks DeleteTable (console, CLI and Terraform). true for prod."
}

variable "dynamodb_point_in_time_recovery" {
  type        = bool
  description = "Continuous backups, restore to any second in the last 35 days. true for prod."
}

variable "enable_failure_endpoint" {
  type        = bool
  description = "Exposes /debug/boom for tracing drills. Never true in prod."
}

# --- CI/CD (Phase 8) ---

variable "github_repository" {
  type        = string
  description = "GitHub repo allowed to deploy, exactly as it appears in the OIDC sub claim: owner/repo, or owner@id/repo@id when immutable subjects are on (case-sensitive)."
  validation {
    condition     = can(regex("^[^/]+/[^/]+$", var.github_repository))
    error_message = "github_repository must look like owner/repo or owner@id/repo@id."
  }
}