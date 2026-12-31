resource "aws_ecr_repository" "this" {
  for_each = toset(["backend", "frontend"])

  name                 = "${local.name}/${each.key}"
  image_tag_mutability = "IMMUTABLE" # every deploy is a new tag (the git commit)
  force_delete         = var.easy_destroy

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "AES256"
  }
}

resource "aws_ecr_lifecycle_policy" "this" {
  for_each   = aws_ecr_repository.this
  repository = each.value.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 10 images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 10 }
      action       = { type = "expire" }
    }]
  })
}
