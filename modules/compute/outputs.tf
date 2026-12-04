output "cluster_name" {
  description = "ECS cluster name."
  value       = aws_ecs_cluster.this.name
}

output "cluster_arn" {
  description = "ECS cluster ARN."
  value       = aws_ecs_cluster.this.arn
}

output "service_names" {
  description = "ECS service name by service."
  value       = { for name, service in aws_ecs_service.this : name => service.name }
}

output "task_definition_families" {
  description = "Task definition family by service."
  value       = { for name, definition in aws_ecs_task_definition.this : name => definition.family }
}

output "autoscaling_group_names" {
  description = "Auto Scaling group by fleet, for instance refreshes."
  value       = { for kind, group in aws_autoscaling_group.this : kind => group.name }
}

output "log_group_names" {
  description = "Container log group by service."
  value       = { for name, group in aws_cloudwatch_log_group.service : name => group.name }
}

output "service_connect_namespace" {
  description = "Service Connect namespace ARN."
  value       = aws_service_discovery_http_namespace.this.arn
}
