# Application Auto Scaling: each ECS service scales between min and max tasks,
# keeping average CPU near the target (target tracking works like a thermostat).

resource "aws_appautoscaling_target" "ecs" {
  for_each = aws_ecs_service.app # frontend, backend

  service_namespace  = "ecs"
  resource_id        = "service/${aws_ecs_cluster.main.name}/${each.value.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  min_capacity       = var.autoscaling_min_capacity
  max_capacity       = var.autoscaling_max_capacity

  tags = {
    Name = "${local.name_prefix}-${each.key}-scaling-target"
  }
}

resource "aws_appautoscaling_policy" "cpu" {
  for_each = aws_appautoscaling_target.ecs

  name               = "${local.name_prefix}-${each.key}-cpu-target-tracking"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = each.value.service_namespace
  resource_id        = each.value.resource_id
  scalable_dimension = each.value.scalable_dimension

  target_tracking_scaling_policy_configuration {
    target_value       = var.autoscaling_cpu_target
    scale_out_cooldown = 60  # add tasks quickly when busy
    scale_in_cooldown  = 300 # remove tasks cautiously to avoid flapping

    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
  }
}
