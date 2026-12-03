# Application Load Balancer: the single public entry point.
# Internet -> listener :80 -> rule "/api/*" -> backend target group
#                          -> default       -> frontend target group

locals {
  # Health check path per service (ports come from local.app_ports in security-groups.tf)
  health_check_paths = {
    frontend = "/"
    backend  = "/api/health"
  }
}

resource "aws_lb" "main" {
  name               = "${local.name_prefix}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = [for subnet in aws_subnet.public : subnet.id]

  drop_invalid_header_fields = true  # reject malformed headers (Security Hub ELB.4)
  enable_deletion_protection = false # the stack is destroyed after every session

  tags = {
    Name = "${local.name_prefix}-alb"
  }
}

resource "aws_lb_target_group" "app" {
  for_each = local.app_ports # frontend = 80, backend = 8080

  name                 = "${local.name_prefix}-${each.key}-tg"
  port                 = each.value
  protocol             = "HTTP"
  target_type          = "ip" # Fargate tasks register by their own private IP
  vpc_id               = aws_vpc.main.id
  deregistration_delay = 30 # seconds to drain in-flight requests (default 300)

  health_check {
    path                = local.health_check_paths[each.key]
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = {
    Name = "${local.name_prefix}-${each.key}-tg"
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app["frontend"].arn
  }

  tags = {
    Name = "${local.name_prefix}-http-listener"
  }
}

resource "aws_lb_listener_rule" "api" {
  listener_arn = aws_lb_listener.http.arn
  priority     = 10

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app["backend"].arn
  }

  condition {
    path_pattern {
      values = ["/api/*"]
    }
  }

  tags = {
    Name = "${local.name_prefix}-api-rule"
  }
}