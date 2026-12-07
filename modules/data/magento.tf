/////////////////////////////////////////////////////////[ MAGENTO ]/////////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Magento application keys: the encryption key (crypt/key in env.php) and the GraphQL ID salt. Generated once per
# environment and read by the app containers as CRYPT_KEY and GRAPHQL_ID_SALT. Changing the encryption key makes
# stored encrypted values unreadable, so the secret ignores later changes to the generator.
# # ---------------------------------------------------------------------------------------------------------------------#
resource "random_password" "magento" {
  for_each = toset(["crypt_key", "graphql_id_salt"])
  length   = 32
  special  = false
}

resource "aws_secretsmanager_secret" "magento" {
  name                    = "${local.name_prefix}/magento"
  description             = "${local.name_prefix}: Magento encryption key and GraphQL ID salt"
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "magento" {
  secret_id = aws_secretsmanager_secret.magento.id
  secret_string = jsonencode({
    crypt_key       = random_password.magento["crypt_key"].result
    graphql_id_salt = random_password.magento["graphql_id_salt"].result
  })

  lifecycle {
    ignore_changes = [secret_string]
  }
}
