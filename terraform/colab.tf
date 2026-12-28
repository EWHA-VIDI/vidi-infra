data "aws_iam_policy_document" "colab_collector" {
  # 수집기는 없는 파일을 읽을 때 NoSuchKey 응답을 기대한다.
  # prefix 조건을 걸면 AccessDenied로 바뀔 수 있어 버킷 전체의 목록 조회를 허용한다.
  statement {
    sid       = "ListBucket"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.data.arn]
  }

  statement {
    sid       = "ReadWriteRuns"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${aws_s3_bucket.data.arn}/runs/*"]
  }

  statement {
    sid       = "DeleteCollectorLock"
    actions   = ["s3:DeleteObject"]
    resources = ["${aws_s3_bucket.data.arn}/runs/control/schema_v1/collector.lock"]
  }
}

# 액세스 키는 state에 남지 않도록 Terraform이 아니라 AWS 콘솔에서 발급한다.
resource "aws_iam_user" "colab_collector" {
  name                 = "vidi-colab-collector"
  permissions_boundary = data.aws_iam_policy.boundary.arn
}

resource "aws_iam_user_policy" "colab_collector" {
  name   = "s3-runs"
  user   = aws_iam_user.colab_collector.name
  policy = data.aws_iam_policy_document.colab_collector.json
}
