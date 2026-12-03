# CloudWatch log groups: one per service, written to by the ECS awslogs driver.
# Created here (not by ECS) so the execution role never needs logs:CreateLogGroup,
# retention is capped, and terraform destroy removes them.

resource "aws_cloudwatch_log_group" "app" {
  for_each = local.app_ports # frontend, backend

  name              = "/ecs/${local.name_prefix}-${each.key}"
  retention_in_days = var.log_retention_days

  tags = {
    Name = "/ecs/${local.name_prefix}-${each.key}"
  }
}