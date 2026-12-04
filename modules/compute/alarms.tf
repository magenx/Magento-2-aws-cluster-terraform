///////////////////////////////////////////////////////////[ ALARMS ]////////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# The alarms map applies to every service, with the dimensions AWS/ECS publishes (R14). The old ASG alarms watched
# GroupInServiceInstances >= 2 with a minimum of 2, and a disk metric that needed a CloudWatch agent nobody ran.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  service_alarms = {
    for item in setproduct(keys(var.services), keys(var.alarms)) : "${item[0]}-${item[1]}" => merge(var.alarms[item[1]], { service = item[0] })
  }
}

resource "aws_cloudwatch_metric_alarm" "service" {
  for_each            = local.service_alarms
  alarm_name          = "${local.name_prefix}-${each.key}"
  alarm_description   = "${local.name_prefix}: ${each.value.service} ${each.value.metric_name} ${each.value.comparison_operator} ${each.value.threshold}"
  namespace           = "AWS/ECS"
  metric_name         = each.value.metric_name
  dimensions          = { ClusterName = aws_ecs_cluster.this.name, ServiceName = aws_ecs_service.this[each.value.service].name }
  comparison_operator = each.value.comparison_operator
  statistic           = each.value.statistic
  threshold           = each.value.threshold
  period              = each.value.period
  evaluation_periods  = each.value.evaluation_periods
  treat_missing_data  = "missing"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}
