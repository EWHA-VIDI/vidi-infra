# frontend, backend 이미지 저장소. 각 레포의 배포 workflow가 커밋 SHA를 태그로 올린다.
locals {
  app_services = toset(["frontend", "backend"])
}

resource "aws_ecr_repository" "app" {
  for_each = local.app_services

  name = "vidi-${each.key}"
  # 같은 태그를 다시 올리지 못하게 해서, 롤백할 때 받은 이미지가 그때와 같음을 보장한다.
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  for_each = aws_ecr_repository.app

  repository = each.value.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "최근 이미지 10개만 남긴다"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 10
      }
      action = { type = "expire" }
    }]
  })
}

# EC2가 이미지를 받을 권한
data "aws_iam_policy_document" "ec2_ecr_pull" {
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid = "PullAppImages"
    actions = [
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
      "ecr:BatchCheckLayerAvailability",
    ]
    resources = [for repo in aws_ecr_repository.app : repo.arn]
  }
}

resource "aws_iam_role_policy" "ec2_ecr_pull" {
  name   = "ecr-pull"
  role   = aws_iam_role.ec2.id
  policy = data.aws_iam_policy_document.ec2_ecr_pull.json
}
