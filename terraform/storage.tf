# runs/에는 수집 데이터를, signup-docs/에는 가입 확인 서류를 저장한다.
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
