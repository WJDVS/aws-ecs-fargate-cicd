# Values printed after apply and readable with "terraform output".
# Some contain the account ID: don't screenshot them uncropped.

output "vpc_id" {
  description = "ID of the project VPC."
  value       = aws_vpc.main.id
}

output "public_subnet_ids" {
  description = "IDs of the public subnets (1a, 1b)."
  value       = { for key, subnet in aws_subnet.public : key => subnet.id }
}

output "alb_security_group_id" {
  description = "Security group of the ALB."
  value       = aws_security_group.alb.id
}

output "tasks_security_group_id" {
  description = "Security group of the ECS tasks."
  value       = aws_security_group.tasks.id
}

output "ecr_repository_urls" {
  description = "Push/pull addresses of the ECR repositories."
  value       = { for name, repo in aws_ecr_repository.app : name => repo.repository_url }
}

output "task_execution_role_arn" {
  description = "ARN of the ECS task execution role."
  value       = aws_iam_role.task_execution.arn
}