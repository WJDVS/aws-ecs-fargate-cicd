# Private image repositories: ecs-fargate-cicd-frontend and ecs-fargate-cicd-backend.
# Images are tagged with the Git commit SHA; IMMUTABLE means a tag can never
# be overwritten, so a tag always identifies exactly one build.

resource "aws_ecr_repository" "app" {
  for_each = var.ecr_repositories

  name                 = "${local.name_prefix}-${each.key}"
  image_tag_mutability = "IMMUTABLE"

  # Allows terraform destroy to remove a repository that still holds images
  # (teardown pattern is decided in Part B).
  force_delete = true

  image_scanning_configuration {
    scan_on_push = true # free basic vulnerability scan of every pushed image
  }

  encryption_configuration {
    encryption_type = "AES256"
  }

  tags = {
    Name = "${local.name_prefix}-${each.key}"
  }
}

# Keep only the newest images; older ones are deleted automatically.
resource "aws_ecr_lifecycle_policy" "app" {
  for_each = aws_ecr_repository.app

  repository = each.value.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Keep only the last ${var.ecr_keep_images} images"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = var.ecr_keep_images
        }
        action = {
          type = "expire"
        }
      }
    ]
  })
}