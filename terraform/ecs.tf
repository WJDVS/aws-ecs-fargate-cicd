# ECS on Fargate: one cluster, one task definition and one service per app.
# Each service keeps its tasks running, registers them with its ALB target group
# and rolls out new task definition revisions with zero downtime.
# Ownership : Terraform builds the platform and the FIRST revision
# at bootstrap; Jenkins owns later deployments (new revisions + update-service).

resource "aws_ecs_cluster" "main" {
  name = "${local.name_prefix}-cluster"

  setting {
    name  = "containerInsights"
    value = "disabled" # paid custom metrics; the free CPUUtilization metric drives Auto Scaling
  }

  tags = {
    Name = "${local.name_prefix}-cluster"
  }
}

resource "aws_ecs_task_definition" "app" {
  for_each = local.app_ports # frontend = 80, backend = 8080

  family                   = "${local.name_prefix}-${each.key}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc" # each task gets its own network interface and IP
  cpu                      = var.task_cpu
  memory                   = var.task_memory
  execution_role_arn       = aws_iam_role.task_execution.arn # lets ECS pull from ECR and write logs

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64" # matches docker build --platform linux/amd64
  }

  container_definitions = jsonencode([
    {
      name      = each.key
      image     = "${aws_ecr_repository.app[each.key].repository_url}:${var.image_tag}"
      essential = true

      portMappings = [
        {
          containerPort = each.value
          protocol      = "tcp"
        }
      ]

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.app[each.key].name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "ecs"
        }
      }
    }
  ])

  tags = {
    Name = "${local.name_prefix}-${each.key}"
  }
}

resource "aws_ecs_service" "app" {
  for_each = local.app_ports

  name             = "${local.name_prefix}-${each.key}-service"
  cluster          = aws_ecs_cluster.main.id
  task_definition  = aws_ecs_task_definition.app[each.key].arn
  desired_count    = var.service_desired_count
  launch_type      = "FARGATE"
  platform_version = "LATEST"

  # Rolling deployment: start new tasks before stopping old ones (zero downtime)
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200
  health_check_grace_period_seconds  = 30

  # Stop a failing rollout and return to the last working revision
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  network_configuration {
    subnets          = [for subnet in aws_subnet.public : subnet.id]
    security_groups  = [aws_security_group.tasks.id]
    assign_public_ip = true # no NAT Gateway: needed to reach ECR and CloudWatch on 443; inbound still ALB-only
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.app[each.key].arn
    container_name   = each.key
    container_port   = each.value
  }

  propagate_tags        = "SERVICE" # copy the service's tags onto every task
  wait_for_steady_state = true      # apply finishes only when tasks are running and healthy

  lifecycle {
    # Attributes owned by something other than Terraform after creation:
    #   desired_count   -> Application Auto Scaling (1-4 tasks at 50% CPU)
    #   task_definition -> Jenkins (registers new revisions and points the
    #                      service at them); without this, a later apply would
    #                      roll the service back to var.image_tag
    ignore_changes = [desired_count, task_definition]
  }

  # A target group must be attached to the ALB before a service can use it
  depends_on = [aws_lb_listener.http, aws_lb_listener_rule.api]

  tags = {
    Name = "${local.name_prefix}-${each.key}-service"
  }
}