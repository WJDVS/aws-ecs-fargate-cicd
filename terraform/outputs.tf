# Values printed after apply and readable with "terraform output".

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

# --- Part B ---

output "app_url" {
  description = "Public URL of the application (ALB, HTTP)"
  value       = "http://${aws_lb.main.dns_name}"
}

output "alb_dns_name" {
  description = "DNS name of the Application Load Balancer"
  value       = aws_lb.main.dns_name
}

output "ecs_cluster_name" {
  description = "ECS cluster name (used by the Jenkins deploy stage)"
  value       = aws_ecs_cluster.main.name
}

output "ecs_service_names" {
  description = "ECS service name per app (used by the Jenkins deploy stage)"
  value       = { for key, service in aws_ecs_service.app : key => service.name }
}

output "deployed_image_tag" {
  description = "Image tag (Git SHA) Terraform deployed at bootstrap. Later deployments are made by Jenkins; check ECS (describe-services) for the live image."
  value       = var.image_tag
}