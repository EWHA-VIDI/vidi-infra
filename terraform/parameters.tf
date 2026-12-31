# 인프라가 만든 값 중 backend가 환경변수로 쓰는 값. 배포 스크립트가 /vidi/prod/backend(사람이 넣는 값)와 합쳐 env 파일로 쓴다.
# 이름은 이 레포가 정하고, backend는 필요한 키를 .env.example에 적어 쓴다.
# PR plan 역할이 이 경로를 읽으므로 비밀값은 넣지 않는다.
locals {
  infra_parameter_path = "/vidi/prod/infra"

  backend_infra_values = {
    S3_DATA_BUCKET        = aws_s3_bucket.data.bucket
    S3_SIGNUP_DOCS_BUCKET = aws_s3_bucket.signup_docs.bucket
    # JDBC URL의 드라이버 옵션은 backend가 정한다. 여기서는 호스트만 넘긴다.
    DB_HOST = aws_db_instance.main.address

    SQS_INGEST_QUEUE_URL = aws_sqs_queue.ingest.url
  }
}

resource "aws_ssm_parameter" "backend_infra" {
  for_each = local.backend_infra_values

  name  = "${local.infra_parameter_path}/${each.key}"
  type  = "String"
  value = each.value
}
