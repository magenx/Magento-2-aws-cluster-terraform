////////////////////////////////////////////////////////[ CERTIFICATES ]//////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Certificates for the ALB (this region) and CloudFront (us-east-1; the same certificate when the region is us-east-1).
# DNS validation (B6): with route53_zone_id the records are created and the apply waits until both certificates are
# issued. Without it, add the records from the certificate_validation_records output, then apply the edge unit.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  separate_cloudfront_certificate = local.region != "us-east-1"
  certificate_names               = distinct(concat([var.domain], var.subject_alternative_names))

  # ACM gives the same validation record to every region of an account, so one set serves both certificates.
  # Keyed by domain name, which is known at plan time. A name and its wildcard share one record.
  certificate_validation_options = {
    for option in aws_acm_certificate.regional.domain_validation_options : option.domain_name => {
      name  = option.resource_record_name
      type  = option.resource_record_type
      value = option.resource_record_value
    }
  }
}

resource "aws_acm_certificate" "regional" {
  domain_name               = var.domain
  subject_alternative_names = setsubtract(local.certificate_names, [var.domain])
  validation_method         = "DNS"
  key_algorithm             = "RSA_2048"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_acm_certificate" "cloudfront" {
  count                     = local.separate_cloudfront_certificate ? 1 : 0
  provider                  = aws.us-east-1
  domain_name               = var.domain
  subject_alternative_names = setsubtract(local.certificate_names, [var.domain])
  validation_method         = "DNS"
  key_algorithm             = "RSA_2048"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "certificate_validation" {
  for_each        = var.route53_zone_id == null ? {} : local.certificate_validation_options
  zone_id         = var.route53_zone_id
  name            = each.value.name
  type            = each.value.type
  records         = [each.value.value]
  ttl             = 300
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "regional" {
  count                   = var.route53_zone_id == null ? 0 : 1
  certificate_arn         = aws_acm_certificate.regional.arn
  validation_record_fqdns = [for record in aws_route53_record.certificate_validation : record.fqdn]
}

resource "aws_acm_certificate_validation" "cloudfront" {
  count                   = var.route53_zone_id != null && local.separate_cloudfront_certificate ? 1 : 0
  provider                = aws.us-east-1
  certificate_arn         = aws_acm_certificate.cloudfront[0].arn
  validation_record_fqdns = [for record in aws_route53_record.certificate_validation : record.fqdn]
}
