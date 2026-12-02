# Terraform settings, the AWS provider, and where Terraform keeps its state.

terraform {
  # Native S3 state locking (use_lockfile) needs Terraform 1.10 or later.
  required_version = ">= 1.10.0, < 2.0.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # Any 6.x release from 6.53 on; never jumps to 7.0 (which may contain
      # breaking changes). The exact version chosen is recorded in
      # .terraform.lock.hcl, which is committed.
      version = "~> 6.53"
    }
  }

  # Remote state in S3 with native locking. The bucket name contains my AWS
  # account ID, so it is NOT written here: it comes from backend.hcl (kept
  # out of Git) when running:  terraform init -backend-config=backend.hcl
  backend "s3" {
    key          = "aws-ecs-fargate-cicd/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.aws_region

  # Applied to every resource this project creates.
  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Owner       = var.owner
      ManagedBy   = "terraform"
    }
  }
}

# Looks up the account I'm signed in to, so the account ID never has to be
# hard-coded in a committed file.
data "aws_caller_identity" "current" {}