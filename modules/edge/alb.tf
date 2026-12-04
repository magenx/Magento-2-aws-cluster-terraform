///////////////////////////////////////////////////[ APPLICATION LOAD BALANCER ]//////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Internal ALB in the private subnets. Only CloudFront reaches it, through the VPC origin: the network unit's ALB
# security group admits the CloudFront origin-facing prefix list on 443 only (S7), so no plain HTTP listener and no
# shared secret header. Requests for any alias go to Varnish (R12); anything else gets the fixed response.
# # ---------------------------------------------------------------------------------------------------------------------#
resource "aws_lb" "this" {
  name                       = "${local.name_prefix}-alb"
  internal                   = true
  load_balancer_type         = "application"
  subnets                    = var.network.private_subnet_ids
  security_groups            = [var.network.alb_security_group_id]
  drop_invalid_header_fields = true
  enable_deletion_protection = var.alb.enable_deletion_protection
  idle_timeout               = var.alb.idle_timeout
  client_keep_alive          = 300

  access_logs {
    bucket  = var.logs_bucket.name
    prefix  = "alb"
    enabled = true
  }
}

resource "aws_lb_target_group" "varnish" {
  name                 = "${local.name_prefix}-varnish"
  port                 = 80
  protocol             = "HTTP"
  vpc_id               = var.network.vpc_id
  target_type          = "ip"
  deregistration_delay = var.alb.deregistration_delay

  health_check {
    path                = var.alb.health_check_path
    interval            = 30
    timeout             = 5
    healthy_threshold   = 3
    unhealthy_threshold = 2
    matcher             = "200"
  }
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = var.alb.ssl_policy
  certificate_arn   = var.certificate_arn

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = var.alb.fixed_response.message_body
      status_code  = var.alb.fixed_response.status_code
    }
  }
}

# A rule takes at most five host names, so the aliases are split into groups of five.
resource "aws_lb_listener_rule" "aliases" {
  for_each     = { for index, hosts in chunklist(var.aliases, 5) : tostring(index) => hosts }
  listener_arn = aws_lb_listener.https.arn
  priority     = 10 + tonumber(each.key)

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.varnish.arn
  }

  condition {
    host_header {
      values = each.value
    }
  }
}

# # ---------------------------------------------------------------------------------------------------------------------#
# Alarms. Host counts are published per target group, so those alarms carry the TargetGroup dimension too (R14).
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  target_group_metrics = ["HealthyHostCount", "UnHealthyHostCount", "RequestCountPerTarget"]
}

resource "aws_cloudwatch_metric_alarm" "alb" {
  for_each          = var.alb.alarms
  alarm_name        = "${local.name_prefix}-alb-${each.key}"
  alarm_description = "${local.name_prefix}: ${each.value.metric_name} ${each.value.comparison_operator} ${each.value.threshold}"
  namespace         = "AWS/ApplicationELB"
  metric_name       = each.value.metric_name
  dimensions = merge(
    { LoadBalancer = aws_lb.this.arn_suffix },
    contains(local.target_group_metrics, each.value.metric_name) ? { TargetGroup = aws_lb_target_group.varnish.arn_suffix } : {},
  )
  comparison_operator = each.value.comparison_operator
  statistic           = each.value.statistic
  threshold           = each.value.threshold
  period              = each.value.period
  evaluation_periods  = each.value.evaluation_periods
  treat_missing_data  = each.value.treat_missing_data
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}
