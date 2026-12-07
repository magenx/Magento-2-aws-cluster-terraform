# Mocked tests: no AWS credentials needed. Run with `tofu test` in modules/edge.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_lb" {
    defaults = {
      arn        = "arn:aws:elasticloadbalancing:eu-west-1:111111111111:loadbalancer/app/magenx-cloud-developer-alb/0123456789abcdef"
      arn_suffix = "app/magenx-cloud-developer-alb/0123456789abcdef"
      dns_name   = "internal-magenx-cloud-developer-alb-1.eu-west-1.elb.amazonaws.com"
    }
  }
  mock_resource "aws_lb_target_group" {
    defaults = {
      arn        = "arn:aws:elasticloadbalancing:eu-west-1:111111111111:targetgroup/magenx-cloud-developer-varnish/0123456789abcdef"
      arn_suffix = "targetgroup/magenx-cloud-developer-varnish/0123456789abcdef"
    }
  }
  mock_resource "aws_lb_listener" {
    defaults = { arn = "arn:aws:elasticloadbalancing:eu-west-1:111111111111:listener/app/magenx-cloud-developer-alb/0123456789abcdef/0123456789abcdef" }
  }
  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      arn            = "arn:aws:cloudfront::111111111111:distribution/E000000000000"
      domain_name    = "d111111abcdef8.cloudfront.net"
      hosted_zone_id = "Z2FDTNDATAQYW2"
    }
  }
}

variables {
  project                    = "magenx-cloud"
  environment                = "developer"
  domain                     = "example.com"
  aliases                    = ["example.com", "*.example.com"]
  certificate_arn            = "arn:aws:acm:eu-west-1:111111111111:certificate/00000000-0000-0000-0000-000000000000"
  cloudfront_certificate_arn = "arn:aws:acm:us-east-1:111111111111:certificate/00000000-0000-0000-0000-000000000000"
  web_acl_arn                = "arn:aws:wafv2:us-east-1:111111111111:global/webacl/magenx-cloud-developer-cloudfront/00000000-0000-0000-0000-000000000000"
  alarm_topic_arn            = "arn:aws:sns:eu-west-1:111111111111:magenx-cloud-developer-devops"
  alb = {
    alarms = {
      target_5xx = { metric_name = "HTTPCode_Target_5XX_Count", comparison_operator = "GreaterThanThreshold", statistic = "Sum", threshold = 50 }
      healthy    = { metric_name = "HealthyHostCount", comparison_operator = "LessThanThreshold", statistic = "Average", threshold = 2 }
    }
  }
  network = {
    vpc_id                = "vpc-0123456789abcdef0"
    private_subnet_ids    = ["subnet-a", "subnet-b"]
    alb_security_group_id = "sg-alb"
  }
  media_bucket = {
    name                 = "magenx-cloud-developer-media-111111111111"
    arn                  = "arn:aws:s3:::magenx-cloud-developer-media-111111111111"
    regional_domain_name = "magenx-cloud-developer-media-111111111111.s3.eu-west-1.amazonaws.com"
  }
  logs_bucket = {
    name        = "magenx-cloud-developer-logs-111111111111"
    domain_name = "magenx-cloud-developer-logs-111111111111.s3.amazonaws.com"
  }
}

run "defaults" {
  command = apply

  assert {
    condition     = aws_lb.this.internal && aws_lb.this.drop_invalid_header_fields && aws_lb.this.enable_deletion_protection
    error_message = "Internal ALB, invalid headers dropped, deletion protection by default."
  }
  assert {
    condition     = one(aws_lb.this.access_logs).bucket == var.logs_bucket.name && one(aws_lb.this.access_logs).prefix == "alb"
    error_message = "B7: ALB access logs under alb/ in the logs bucket, where its policy allows them."
  }
  assert {
    condition     = toset(one(one(aws_lb_listener_rule.aliases["0"].condition).host_header).values) == toset(["example.com", "*.example.com"])
    error_message = "R12: every alias reaches Varnish."
  }
  assert {
    condition     = one(aws_lb_listener.https.default_action).type == "fixed-response"
    error_message = "Unknown hosts get the fixed response."
  }
  assert {
    condition     = aws_cloudfront_distribution.this.web_acl_id == var.web_acl_arn
    error_message = "S2: the web ACL is attached."
  }
  assert {
    condition = (
      one(aws_cloudfront_distribution.this.default_cache_behavior).cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" &&
      one(aws_cloudfront_distribution.this.default_cache_behavior).origin_request_policy_id == "216adef6-5c7f-47e4-b989-5492eafa07d3"
    )
    error_message = "S1: dynamic pages are not cached at the edge and get every viewer header, cookie and query string."
  }
  assert {
    condition = alltrue(concat(
      [one(aws_cloudfront_distribution.this.default_cache_behavior).viewer_protocol_policy == "redirect-to-https"],
      [for behavior in aws_cloudfront_distribution.this.ordered_cache_behavior : behavior.viewer_protocol_policy == "redirect-to-https"],
    ))
    error_message = "R13: HTTP viewers are redirected."
  }
  assert {
    condition = (
      [for behavior in aws_cloudfront_distribution.this.ordered_cache_behavior : "${behavior.path_pattern}>${behavior.target_origin_id}"] == ["/static/*>alb", "/media/*>media"]
    )
    error_message = "Static paths are cached from the ALB, media paths from the bucket."
  }
  assert {
    condition     = one(one(aws_cloudfront_response_headers_policy.security.security_headers_config).strict_transport_security).access_control_max_age_sec == 31536000
    error_message = "S12: HSTS for a year."
  }
  assert {
    condition     = length(aws_route53_record.aliases) == 0 && output.dns_records["*.example.com"].value == "d111111abcdef8.cloudfront.net"
    error_message = "Without a hosted zone, the records are an output."
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.alb["healthy"].dimensions == tomap({ LoadBalancer = "app/magenx-cloud-developer-alb/0123456789abcdef", TargetGroup = "targetgroup/magenx-cloud-developer-varnish/0123456789abcdef" })
    error_message = "R14: host count alarms carry the target group."
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.alb["target_5xx"].dimensions == tomap({ LoadBalancer = "app/magenx-cloud-developer-alb/0123456789abcdef" })
    error_message = "Load balancer alarms carry the load balancer only."
  }
}

run "zone_and_many_aliases" {
  command = apply

  variables {
    aliases         = ["example.com", "www.example.com", "a.example.com", "b.example.com", "c.example.com", "d.example.com"]
    route53_zone_id = "Z0123456789ABCDEFGHIJ"
    cloudfront      = { is_ipv6_enabled = false, origin_shield = true, media_paths = ["/media/catalog/*"] }
  }

  assert {
    condition     = length(aws_lb_listener_rule.aliases) == 2 && aws_lb_listener_rule.aliases["1"].priority == 11
    error_message = "Rules hold five host names each."
  }
  assert {
    condition     = length(aws_route53_record.aliases) == 6 && alltrue([for record in values(aws_route53_record.aliases) : record.type == "A"])
    error_message = "With a hosted zone, one A record per alias, and AAAA only with IPv6."
  }
  assert {
    condition     = one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "media"]).origin_shield[0].origin_shield_region == "eu-west-1"
    error_message = "Origin shield in the bucket region when enabled."
  }
}

run "rejects_bad_input" {
  command = plan

  variables {
    aliases    = ["Example.com"]
    alb        = { fixed_response = { status_code = "302" } }
    cloudfront = { price_class = "PriceClass_50", static_paths = ["static/*"] }
  }

  expect_failures = [var.aliases, var.alb, var.cloudfront]
}
