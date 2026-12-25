# 수집 데이터 버킷. runs/ 아래에 저장한다.
# 30일 뒤 실제로 삭제해야 하는 데이터가 있어 버전 관리는 켜지 않는다.
resource "aws_s3_bucket" "data" {
  bucket_prefix = "vidi-data-"
}

resource "aws_s3_bucket_public_access_block" "data" {
  bucket = aws_s3_bucket.data.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

output "data_bucket_name" {
  description = "수집기의 VIDI_DATA_BUCKET에 넣을 버킷 이름"
  value       = aws_s3_bucket.data.bucket
}

# 가입 서류 버킷. 개인정보가 있어 backend만 접근한다.
resource "aws_s3_bucket" "signup_docs" {
  bucket_prefix = "vidi-signup-docs-"
}

resource "aws_s3_bucket_public_access_block" "signup_docs" {
  bucket = aws_s3_bucket.signup_docs.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

output "signup_docs_bucket_name" {
  description = "backend가 가입 서류를 저장할 버킷 이름"
  value       = aws_s3_bucket.signup_docs.bucket
}

# backend(EC2) 권한.
# 분석 결과는 manifest에 적힌 파일을 읽어 적재만 하므로 runs/ 읽기만 준다.
# 가입 서류는 저장·조회와 재신청 시 교체가 필요해 읽기·쓰기·삭제를 준다.
data "aws_iam_policy_document" "ec2_storage" {
  statement {
    sid       = "ListDataRuns"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.data.arn]

    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["runs/*"]
    }
  }

  statement {
    sid       = "ReadDataRuns"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.data.arn}/runs/*"]
  }

  statement {
    sid       = "ReadWriteSignupDocs"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.signup_docs.arn}/*"]
  }
}

resource "aws_iam_role_policy" "ec2_storage" {
  name   = "s3-storage"
  role   = aws_iam_role.ec2.id
  policy = data.aws_iam_policy_document.ec2_storage.json
}
