# Mocked tests: no AWS credentials needed. Run with `tofu test` in modules/network.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-1", name = "eu-west-1" }
  }
  mock_data "aws_availability_zones" {
    defaults = { names = ["eu-west-1a", "eu-west-1b", "eu-west-1c"], zone_ids = ["euw1-az1", "euw1-az2", "euw1-az3"] }
  }
  mock_data "aws_availability_zone" {
    defaults = { name_suffix = "a", zone_id = "euw1-az1" }
  }
  mock_data "aws_ami" {
    defaults = { id = "ami-00000000000000000" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_ec2_managed_prefix_list" {
    defaults = { id = "pl-0000cloudfront" }
  }
  mock_resource "aws_vpc" {
    defaults = { cidr_block = "10.0.0.0/16" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:eu-west-1:111111111111:log-group:/aws/vpc/magenx-cloud-developer/flow-logs" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111111111111:role/magenx-cloud-developer-vpc-flow-logs" }
  }
}

variables {
  project     = "magenx-cloud"
  environment = "developer"
  vpc = {
    cidr_block              = "10.0.0.0/16"
    availability_zone_total = 2
  }
  kms_key_arn = "arn:aws:kms:eu-west-1:111111111111:key/00000000-0000-0000-0000-000000000000"
}

run "security_groups" {
  command = apply

  assert {
    condition     = length(aws_security_group.this) == 10 && aws_security_group.this["ecs_instances"].name == "magenx-cloud-developer-ecs-instances"
    error_message = "Ten groups named <name_prefix>-<role>."
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.this["alb_https_from_cloudfront"].prefix_list_id == "pl-0000cloudfront"
    error_message = "The ALB admits only the CloudFront origin-facing prefix list."
  }
  assert {
    condition = alltrue([
      for key, rule in aws_vpc_security_group_ingress_rule.this : rule.cidr_ipv4 == null
    ])
    error_message = "S7: no group admits an IP range; data stores admit only security groups."
  }
  assert {
    condition = alltrue([
      for key in ["database_from_backend", "cache_from_backend", "search_from_backend", "mq_amqps_from_backend", "efs_from_backend"] :
      aws_vpc_security_group_ingress_rule.this[key].referenced_security_group_id == aws_security_group.this["backend"].id
    ])
    error_message = "S7: the data stores admit the backend tasks."
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.this["mq_amqps_from_backend"].from_port == 5671
    error_message = "R3: Amazon MQ RabbitMQ listens on 5671 (AMQPS)."
  }
  assert {
    condition = toset([
      for key, rule in aws_vpc_security_group_egress_rule.internet : rule.from_port if rule.security_group_id == aws_security_group.this["backend"].id
    ]) == toset([443, 587])
    error_message = "R2: the backend reaches the internet on 443 and 587 only."
  }
  assert {
    condition = length([
      for key, rule in merge(aws_vpc_security_group_egress_rule.this, aws_vpc_security_group_egress_rule.internet) : key
      if contains([for role in ["database", "cache", "search", "mq", "efs"] : aws_security_group.this[role].id], rule.security_group_id)
    ]) == 0
    error_message = "Data stores have no egress rules."
  }
}

run "flow_logs" {
  command = apply

  assert {
    condition     = aws_flow_log.vpc[0].traffic_type == "REJECT" && aws_flow_log.vpc[0].log_destination_type == "cloud-watch-logs"
    error_message = "Flow logs record rejected traffic to CloudWatch Logs by default."
  }
  assert {
    condition     = aws_flow_log.vpc[0].log_destination == aws_cloudwatch_log_group.flow_logs[0].arn && aws_flow_log.vpc[0].iam_role_arn == aws_iam_role.flow_logs[0].arn
    error_message = "Flow logs deliver to the log group with the delivery role."
  }
  assert {
    condition     = aws_cloudwatch_log_group.flow_logs[0].name == "/aws/vpc/magenx-cloud-developer/flow-logs" && aws_cloudwatch_log_group.flow_logs[0].kms_key_id == var.kms_key_arn && aws_cloudwatch_log_group.flow_logs[0].retention_in_days == 30
    error_message = "The log group is named per environment, encrypted with the environment key and kept 30 days."
  }
  assert {
    condition     = output.flow_logs_log_group_name == "/aws/vpc/magenx-cloud-developer/flow-logs"
    error_message = "The log group name is an output."
  }
}

run "flow_logs_disabled" {
  command = plan

  variables {
    flow_logs = { enabled = false }
  }

  assert {
    condition     = length(aws_flow_log.vpc) == 0 && length(aws_cloudwatch_log_group.flow_logs) == 0 && length(aws_iam_role.flow_logs) == 0
    error_message = "enabled = false creates no flow log resources."
  }
}

run "custom_database_port" {
  command = plan

  variables {
    database_port        = 3307
    backend_egress_ports = [443]
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.this["database_from_backend"].from_port == 3307 && aws_vpc_security_group_egress_rule.this["backend_to_database"].to_port == 3307
    error_message = "The database rules follow database_port."
  }
  assert {
    condition     = !contains(keys(aws_vpc_security_group_egress_rule.internet), "backend_587")
    error_message = "backend_egress_ports sets the internet ports."
  }
}

run "rejects_bad_input" {
  command = plan

  variables {
    vpc           = { cidr_block = "10.0.0.0/24", availability_zone_total = 9 }
    database_port = 80
    flow_logs     = { traffic_type = "SOME", retention_days = 31 }
  }

  expect_failures = [var.vpc, var.database_port, var.flow_logs]
}
