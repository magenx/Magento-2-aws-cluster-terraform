output "vpc_id" {
  description = "VPC ID."
  value       = module.vpc.vpc_id
}

output "vpc_cidr_block" {
  description = "VPC IPv4 range."
  value       = module.vpc.vpc_cidr_block
}

output "azs" {
  description = "Availability zones in use."
  value       = module.vpc.azs
}

output "primary_az" {
  description = "Availability zone of the single-zone resources."
  value       = module.vpc.primary_az
}

output "private_subnet_ids" {
  description = "Private subnets, one per zone."
  value       = module.vpc.private_subnets
}

output "primary_private_subnet_id" {
  description = "Private subnet in the primary zone."
  value       = module.vpc.primary_private_subnet_id
}

output "database_subnet_ids" {
  description = "Database subnets, one per zone. Empty without create_database_subnet."
  value       = module.vpc.database_subnets
}

output "primary_database_subnet_id" {
  description = "Database subnet in the primary zone."
  value       = module.vpc.primary_database_subnet_id
}

output "database_subnet_group_name" {
  description = "RDS subnet group of the database subnets."
  value       = module.vpc.database_subnet_group_name
}

output "security_group_ids" {
  description = "Security group ID by role: alb, varnish, backend, ecs_instances, database, cache, search, mq, efs, codebuild."
  value       = { for role, group in aws_security_group.this : role => group.id }
}

output "flow_logs_log_group_name" {
  description = "Log group of the VPC flow logs. Null when flow_logs.enabled is false."
  value       = one(aws_cloudwatch_log_group.flow_logs[*].name)
}
