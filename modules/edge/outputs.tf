output "alb_arn" {
  description = "Internal ALB."
  value       = aws_lb.this.arn
}

output "alb_arn_suffix" {
  description = "ALB ARN suffix, the LoadBalancer dimension of its metrics."
  value       = aws_lb.this.arn_suffix
}

output "target_group_arn" {
  description = "Varnish target group: the compute unit registers the Varnish tasks in it."
  value       = aws_lb_target_group.varnish.arn
}

output "target_group_arn_suffix" {
  description = "Target group ARN suffix, for metrics and autoscaling."
  value       = aws_lb_target_group.varnish.arn_suffix
}

output "distribution_id" {
  description = "CloudFront distribution ID, for invalidations."
  value       = aws_cloudfront_distribution.this.id
}

output "distribution_arn" {
  description = "CloudFront distribution ARN."
  value       = aws_cloudfront_distribution.this.arn
}

output "distribution_domain_name" {
  description = "CloudFront domain name the aliases point to."
  value       = aws_cloudfront_distribution.this.domain_name
}

output "dns_records" {
  description = "Records to add by hand without a hosted zone. At the apex, use an ALIAS or ANAME record where the DNS provider offers one."
  value       = { for alias in var.aliases : alias => { type = "CNAME", value = aws_cloudfront_distribution.this.domain_name } }
}
