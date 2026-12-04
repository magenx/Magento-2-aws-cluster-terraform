/////////////////////////////////////////////////////////////[ DNS ]//////////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# With a hosted zone, every alias points to the distribution. Without one, add the records by hand from the
# dns_records output.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  alias_records = var.route53_zone_id == null ? {} : {
    for item in setproduct(var.aliases, ["A", "AAAA"]) : "${item[0]}/${item[1]}" => { name = item[0], type = item[1] }
    if item[1] == "A" || var.cloudfront.is_ipv6_enabled
  }
}

resource "aws_route53_record" "aliases" {
  for_each = local.alias_records
  zone_id  = var.route53_zone_id
  name     = each.value.name
  type     = each.value.type

  alias {
    name                   = aws_cloudfront_distribution.this.domain_name
    zone_id                = aws_cloudfront_distribution.this.hosted_zone_id
    evaluate_target_health = false
  }
}
