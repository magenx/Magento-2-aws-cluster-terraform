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
}

variables {
  project     = "magenx-cloud"
  environment = "developer"
  vpc = {
    cidr_block              = "10.0.0.0/16"
    availability_zone_total = 2
  }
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
  }

  expect_failures = [var.vpc, var.database_port]
}
