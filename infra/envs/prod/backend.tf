terraform {
  required_version = ">= 1.11.0, < 2.0.0"
  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 6.0" }
    random = { source = "hashicorp/random", version = "~> 3.7" }
  }
  backend "s3" {
    bucket       = "tfstate-283391396849-apse2"
    key          = "products-api/prod/terraform.tfstate"
    region       = "ap-southeast-2"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region              = "ap-southeast-2"
  allowed_account_ids = ["283391396849"]
  default_tags {
    tags = {
      Project   = "products-api"
      Env       = "prod"
      Owner     = "kodi"
      ManagedBy = "terraform"
      Stack     = "products-api-prod"
    }
  }
}
