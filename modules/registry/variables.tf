variable "repositories" {
  description = "ECR repositories by name. S9: tags are IMMUTABLE and force_delete is off unless set."
  type = map(object({
    image_tag_mutability = optional(string, "IMMUTABLE")
    force_delete         = optional(bool, false)
  }))

  validation {
    condition     = length(var.repositories) > 0 && alltrue([for name in keys(var.repositories) : can(regex("^[a-z][a-z0-9-]{1,30}$", name))])
    error_message = "repositories needs at least one short lowercase name, for example backend."
  }
  validation {
    condition     = alltrue([for repository in values(var.repositories) : contains(["IMMUTABLE", "MUTABLE"], repository.image_tag_mutability)])
    error_message = "image_tag_mutability must be IMMUTABLE or MUTABLE."
  }
}

variable "keep_images" {
  description = "Tagged images to keep per repository. Older ones expire; untagged images expire after 7 days."
  type        = number
  default     = 10

  validation {
    condition     = var.keep_images >= 3 && var.keep_images <= 1000
    error_message = "keep_images must be between 3 and 1000: deployed images must not expire."
  }
}

variable "image_push" {
  description = "GitHub Actions jobs that push images: repository (owner/name) and GitHub environment. Null repository: no push role."
  type = object({
    repository  = optional(string)
    environment = optional(string)
  })
  default = {}

  validation {
    condition     = var.image_push.repository == null || can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.image_push.repository))
    error_message = "image_push.repository must be owner/name."
  }
}
