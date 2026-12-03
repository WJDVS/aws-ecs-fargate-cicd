# Inputs for the aws-ecs-fargate-cicd stack. Values live in terraform.tfvars.

variable "aws_region" {
  description = "AWS region for every resource."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Project name; prefix for every resource name (ecs-fargate-cicd-...)."
  type        = string
  default     = "ecs-fargate-cicd"
}

variable "environment" {
  description = "Environment name used in tags."
  type        = string
  default     = "dev"
}

variable "owner" {
  description = "Person responsible for these resources (Owner tag)."
  type        = string
}

variable "vpc_cidr" {
  description = "IP address range of the project VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnets" {
  description = "Public subnets, keyed by short name (1a, 1b), each with its Availability Zone and IP range."
  type = map(object({
    az   = string
    cidr = string
  }))
}

variable "ecr_repositories" {
  description = "Short names of the ECR repositories to create."
  type        = set(string)
  default     = ["frontend", "backend"]
}

variable "ecr_keep_images" {
  description = "How many images each ECR repository keeps; older ones are deleted automatically."
  type        = number
  default     = 10
}

variable "log_retention_days" {
  description = "Days to keep container logs in CloudWatch Logs"
  type        = number
  default     = 7
}

# Values computed once and reused in many files.
locals {
  name_prefix = var.project
}