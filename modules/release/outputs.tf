output "codebuild_project_name" {
  description = "Release build project, for manual runs: aws codebuild start-build with RELEASE_FILE set."
  value       = aws_codebuild_project.release.name
}

output "release_key_pattern" {
  description = "Object keys in the releases bucket that start a deployment."
  value       = "${var.release.key_prefix}<name>.tar.gz"
}

output "dead_letter_queue_url" {
  description = "Events that could not start a build."
  value       = aws_sqs_queue.dead_letter.id
}
