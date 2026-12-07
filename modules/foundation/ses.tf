///////////////////////////////////////////////////[ SIMPLE EMAIL SERVICE ]///////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Domain identity with Easy DKIM, a configuration set that streams events to CloudWatch, and (smtp_user) SMTP
# credentials for Magento. S6: the SMTP user may send only from the domain, and its credentials live in Secrets
# Manager. They are also in the state, which OpenTofu encrypts. Rotate them with:
#   terragrunt run -- apply -replace='aws_iam_access_key.smtp[0]'
# # ---------------------------------------------------------------------------------------------------------------------#
resource "aws_sesv2_configuration_set" "this" {
  configuration_set_name = "${local.name_prefix}-events"

  delivery_options {
    tls_policy = "REQUIRE"
  }
  reputation_options {
    reputation_metrics_enabled = true
  }
  sending_options {
    sending_enabled = true
  }
}

resource "aws_sesv2_configuration_set_event_destination" "cloudwatch" {
  configuration_set_name = aws_sesv2_configuration_set.this.configuration_set_name
  event_destination_name = "cloudwatch"

  event_destination {
    enabled              = true
    matching_event_types = ["BOUNCE", "COMPLAINT", "DELIVERY", "REJECT", "SEND"]

    cloud_watch_destination {
      dimension_configuration {
        default_dimension_value = "default"
        dimension_name          = "ses:configuration-set"
        dimension_value_source  = "MESSAGE_TAG"
      }
    }
  }
}

resource "aws_sesv2_email_identity" "domain" {
  email_identity         = var.domain
  configuration_set_name = aws_sesv2_configuration_set.this.configuration_set_name
}

locals {
  # Easy DKIM always issues three tokens. They are unknown until the identity exists.
  dkim_tokens = try(aws_sesv2_email_identity.domain.dkim_signing_attributes[0].tokens, [])
  dkim_records = {
    for index in range(3) : "dkim${index}" => {
      name  = "${try(local.dkim_tokens[index], "")}._domainkey.${var.domain}"
      value = "${try(local.dkim_tokens[index], "")}.dkim.amazonses.com"
    }
  }
}

resource "aws_route53_record" "dkim" {
  for_each = var.route53_zone_id == null ? {} : local.dkim_records
  zone_id  = var.route53_zone_id
  name     = each.value.name
  type     = "CNAME"
  records  = [each.value.value]
  ttl      = 1800
}

# One service user with one inline policy: a group would add a resource and no control.
#trivy:ignore:AWS-0143
resource "aws_iam_user" "smtp" {
  count = var.smtp_user ? 1 : 0
  name  = "${local.name_prefix}-ses-smtp"
}

data "aws_iam_policy_document" "smtp" {
  statement {
    sid       = "SendFromTheDomainOnly"
    actions   = ["ses:SendRawEmail"]
    resources = [aws_sesv2_email_identity.domain.arn, aws_sesv2_configuration_set.this.arn]
    condition {
      test     = "StringLike"
      variable = "ses:FromAddress"
      values   = ["*@${var.domain}"]
    }
  }
}

resource "aws_iam_user_policy" "smtp" {
  count  = var.smtp_user ? 1 : 0
  name   = "ses-send-from-${var.domain}"
  user   = aws_iam_user.smtp[0].name
  policy = data.aws_iam_policy_document.smtp.json
}

resource "aws_iam_access_key" "smtp" {
  count = var.smtp_user ? 1 : 0
  user  = aws_iam_user.smtp[0].name
}

resource "aws_secretsmanager_secret" "smtp" {
  count                   = var.smtp_user ? 1 : 0
  name                    = "${local.name_prefix}/ses-smtp"
  description             = "${local.name_prefix}: SES SMTP credentials for Magento"
  kms_key_id              = aws_kms_key.environment.arn
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "smtp" {
  count     = var.smtp_user ? 1 : 0
  secret_id = aws_secretsmanager_secret.smtp[0].id
  secret_string = jsonencode({
    host     = "email-smtp.${local.region}.amazonaws.com"
    port     = 587
    username = aws_iam_access_key.smtp[0].id
    password = aws_iam_access_key.smtp[0].ses_smtp_password_v4
  })
}
