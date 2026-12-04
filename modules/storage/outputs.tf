output "bucket_names" {
  description = "Bucket name by role."
  value       = { for role, bucket in aws_s3_bucket.this : role => bucket.id }
}

output "bucket_arns" {
  description = "Bucket ARN by role."
  value       = { for role, bucket in aws_s3_bucket.this : role => bucket.arn }
}

output "bucket_regional_domain_names" {
  description = "Regional domain name by role, for CloudFront origins."
  value       = { for role, bucket in aws_s3_bucket.this : role => bucket.bucket_regional_domain_name }
}

output "logs_bucket_domain_name" {
  description = "Domain name of the logs bucket, for CloudFront standard logging."
  value       = aws_s3_bucket.this["logs"].bucket_domain_name
}

output "efs_id" {
  description = "EFS file system ID."
  value       = aws_efs_file_system.this.id
}

output "efs_arn" {
  description = "EFS file system ARN."
  value       = aws_efs_file_system.this.arn
}

output "efs_dns_name" {
  description = "EFS DNS name, for mounts outside ECS (CodeBuild)."
  value       = aws_efs_file_system.this.dns_name
}

output "efs_access_points" {
  description = "Access point ID and read-only flag by name, for the ECS volumes and mount points."
  value = {
    for name, point in aws_efs_access_point.this : name => {
      id        = point.id
      read_only = var.efs_access_points[name].read_only
    }
  }
}
