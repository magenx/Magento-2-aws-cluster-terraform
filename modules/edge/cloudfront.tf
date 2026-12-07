///////////////////////////////////////////////////////////[ CLOUDFRONT ]////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# One distribution for the store, with the web ACL attached (S2).
# - Default behavior: every method to the ALB, no edge caching, all viewer headers, cookies and query strings (S1).
#   Varnish does the full-page cache and knows which pages are private.
# - static_paths: cached at the edge; Magento versions the static URLs, so long TTLs are safe.
# - media_paths: read from the media bucket through origin access control, cached at the edge.
# Viewers on HTTP are redirected to HTTPS (R13); responses carry the security headers (S12).
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  # AWS managed policies: the IDs are the same in every account.
  cache_policy_caching_disabled        = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" # Managed-CachingDisabled
  cache_policy_caching_optimized       = "658327ea-f89d-4fab-a63d-7e88639e58f6" # Managed-CachingOptimized
  origin_request_policy_all_viewer     = "216adef6-5c7f-47e4-b989-5492eafa07d3" # Managed-AllViewer
  origin_request_policy_cors_s3_origin = "88a5eaf4-2fd4-4709-b370-b4c650ea3fcf" # Managed-CORS-S3Origin

  cached_behaviors = concat(
    [for path in var.cloudfront.static_paths : { path = path, origin = "alb", origin_request_policy = aws_cloudfront_origin_request_policy.static.id }],
    [for path in var.cloudfront.media_paths : { path = path, origin = "media", origin_request_policy = local.origin_request_policy_cors_s3_origin }],
  )
}

resource "aws_cloudfront_vpc_origin" "alb" {
  vpc_origin_endpoint_config {
    name                   = "${local.name_prefix}-alb"
    arn                    = aws_lb.this.arn
    http_port              = 80
    https_port             = 443
    origin_protocol_policy = "https-only"

    origin_ssl_protocols {
      items    = ["TLSv1.2"]
      quantity = 1
    }
  }
}

resource "aws_cloudfront_origin_access_control" "media" {
  name                              = "${local.name_prefix}-media"
  description                       = "${local.name_prefix}: media bucket"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# The ALB forwards by host name, so the cached static paths still send Host; nothing else reaches the origin.
resource "aws_cloudfront_origin_request_policy" "static" {
  name    = "${local.name_prefix}-static"
  comment = "${local.name_prefix}: Host header only"

  headers_config {
    header_behavior = "whitelist"
    headers {
      items = ["Host"]
    }
  }
  cookies_config {
    cookie_behavior = "none"
  }
  query_strings_config {
    query_string_behavior = "none"
  }
}

# Magento sets its own frame and referrer policies; CloudFront adds them only where the origin did not.
resource "aws_cloudfront_response_headers_policy" "security" {
  name    = "${local.name_prefix}-security-headers"
  comment = "${local.name_prefix}: HSTS and other security headers"

  security_headers_config {
    strict_transport_security {
      access_control_max_age_sec = var.cloudfront.hsts_max_age
      include_subdomains         = true
      preload                    = false
      override                   = true
    }
    content_type_options {
      override = true
    }
    referrer_policy {
      referrer_policy = "strict-origin-when-cross-origin"
      override        = false
    }
    frame_options {
      frame_option = "SAMEORIGIN"
      override     = false
    }
  }
}

resource "aws_cloudfront_distribution" "this" {
  enabled             = true
  comment             = "${local.name_prefix}: ${var.domain}"
  aliases             = var.aliases
  http_version        = var.cloudfront.http_version
  is_ipv6_enabled     = var.cloudfront.is_ipv6_enabled
  price_class         = var.cloudfront.price_class
  web_acl_id          = var.web_acl_arn
  wait_for_deployment = var.cloudfront.wait_for_deployment
  retain_on_delete    = var.cloudfront.retain_on_delete

  origin {
    origin_id   = "alb"
    domain_name = aws_lb.this.dns_name

    vpc_origin_config {
      vpc_origin_id            = aws_cloudfront_vpc_origin.alb.id
      origin_keepalive_timeout = 60
      origin_read_timeout      = var.cloudfront.origin_read_timeout
    }
  }

  origin {
    origin_id                = "media"
    domain_name              = var.media_bucket.regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.media.id

    dynamic "origin_shield" {
      for_each = var.cloudfront.origin_shield ? [1] : []
      content {
        enabled              = true
        origin_shield_region = local.region
      }
    }
  }

  default_cache_behavior {
    target_origin_id           = "alb"
    allowed_methods            = ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]
    cached_methods             = ["GET", "HEAD"]
    cache_policy_id            = local.cache_policy_caching_disabled
    origin_request_policy_id   = local.origin_request_policy_all_viewer
    response_headers_policy_id = aws_cloudfront_response_headers_policy.security.id
    viewer_protocol_policy     = "redirect-to-https"
    compress                   = true
  }

  dynamic "ordered_cache_behavior" {
    for_each = local.cached_behaviors
    content {
      path_pattern               = ordered_cache_behavior.value.path
      target_origin_id           = ordered_cache_behavior.value.origin
      allowed_methods            = ["GET", "HEAD", "OPTIONS"]
      cached_methods             = ["GET", "HEAD"]
      cache_policy_id            = local.cache_policy_caching_optimized
      origin_request_policy_id   = ordered_cache_behavior.value.origin_request_policy
      response_headers_policy_id = aws_cloudfront_response_headers_policy.security.id
      viewer_protocol_policy     = "redirect-to-https"
      compress                   = true
    }
  }

  # Country blocking is a web ACL rule (foundation), so it shows in the WAF logs.
  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    acm_certificate_arn      = var.cloudfront_certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = var.cloudfront.minimum_protocol_version
  }

  logging_config {
    bucket          = var.logs_bucket.domain_name
    prefix          = "cloudfront/"
    include_cookies = false
  }
}

resource "aws_cloudfront_monitoring_subscription" "this" {
  count           = var.cloudfront.monitoring_subscription ? 1 : 0
  distribution_id = aws_cloudfront_distribution.this.id

  monitoring_subscription {
    realtime_metrics_subscription_config {
      realtime_metrics_subscription_status = "Enabled"
    }
  }
}
