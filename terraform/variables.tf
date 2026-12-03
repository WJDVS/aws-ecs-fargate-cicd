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

variable "image_tag" {
  description = "Image tag to deploy for both services: the short Git SHA of the pushed commit"
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{7,40}$", var.image_tag))
    error_message = "image_tag must be a Git commit SHA (7 to 40 lowercase hex characters), never \"latest\"."
  }
}

variable "task_cpu" {
  description = "CPU units per Fargate task (1024 = 1 vCPU)"
  type        = number
  default     = 512
}

variable "task_memory" {
  description = "Memory per Fargate task in MiB (must be a valid pair with task_cpu)"
  type        = number
  default     = 1024
}

variable "service_desired_count" {
  description = "Tasks per service when first created (Auto Scaling manages it afterwards)"
  type        = number
  default     = 1
}

variable "autoscaling_min_capacity" {
  description = "Minimum number of tasks per service"
  type        = number
  default     = 1
}

variable "autoscaling_max_capacity" {
  description = "Maximum number of tasks per service"
  type        = number
  default     = 4

  validation {
    condition     = var.autoscaling_max_capacity >= var.autoscaling_min_capacity
    error_message = "autoscaling_max_capacity must be greater than or equal to autoscaling_min_capacity."
  }
}

variable "autoscaling_cpu_target" {
  description = "Average CPU utilization (%) that target tracking keeps each service near"
  type        = number
  default     = 50
}

# Values computed once and reused in many files.
locals {
  name_prefix = var.project
}