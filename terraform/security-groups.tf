# Firewalls. The only way into the containers is through the ALB.
#   Internet --80--> ALB (alb-sg) --80/8080--> tasks (tasks-sg) --443--> ECR / CloudWatch
# Terraform removes AWS's default "allow all outbound" rule, so every allowed
# direction is listed explicitly (least privilege).

locals {
  # Ports the ALB forwards to: frontend (nginx) and backend (Express).
  app_ports = {
    frontend = 80
    backend  = 8080
  }
}

# ---------- ALB security group ----------
resource "aws_security_group" "alb" {
  name        = "${local.name_prefix}-alb-sg"
  description = "ALB: HTTP from the internet; forwards only to the app tasks"
  vpc_id      = aws_vpc.main.id

  tags = {
    Name = "${local.name_prefix}-alb-sg"
  }
}

resource "aws_vpc_security_group_ingress_rule" "alb_http_from_internet" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTP from anywhere"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "alb_to_tasks" {
  for_each = local.app_ports

  security_group_id            = aws_security_group.alb.id
  description                  = "To ${each.key} tasks on port ${each.value}"
  ip_protocol                  = "tcp"
  from_port                    = each.value
  to_port                      = each.value
  referenced_security_group_id = aws_security_group.tasks.id
}

# ---------- Tasks security group ----------
resource "aws_security_group" "tasks" {
  name        = "${local.name_prefix}-tasks-sg"
  description = "ECS tasks: inbound only from the ALB; outbound HTTPS only"
  vpc_id      = aws_vpc.main.id

  tags = {
    Name = "${local.name_prefix}-tasks-sg"
  }
}

resource "aws_vpc_security_group_ingress_rule" "tasks_from_alb" {
  for_each = local.app_ports

  security_group_id            = aws_security_group.tasks.id
  description                  = "${each.key} port ${each.value} from the ALB only"
  ip_protocol                  = "tcp"
  from_port                    = each.value
  to_port                      = each.value
  referenced_security_group_id = aws_security_group.alb.id
}

resource "aws_vpc_security_group_egress_rule" "tasks_https_out" {
  security_group_id = aws_security_group.tasks.id
  description       = "HTTPS out: pull images from ECR, send logs to CloudWatch"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}