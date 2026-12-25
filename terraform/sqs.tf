# 분석 결과 적재 큐. Colab이 최종 manifest를 올리면 backend가 메시지를 받아 MySQL에 적재한다.
# 적재가 계속 실패한 메시지는 DLQ로 옮겨 원인을 확인한다.

# 최종 manifest 파일 이름. 팀 결정 대기 중이다(VIDI-140, 제안값 run-manifest.json).
# 수집기가 runs/ 아래 체크포인트에도 manifest.json을 올리므로 manifest.json으로 두지 않는다.
variable "final_manifest_name" {
  description = "S3 알림을 보낼 최종 manifest 파일 이름"
  type        = string
  default     = "run-manifest.json"

  validation {
    condition     = var.final_manifest_name != "manifest.json"
    error_message = "수집기 체크포인트의 manifest.json과 구분되는 이름이어야 한다."
  }
}

resource "aws_sqs_queue" "ingest_dlq" {
  name                    = "vidi-ingest-dlq"
  sqs_managed_sse_enabled = true

  # 원인을 확인할 시간을 두기 위해 최대 보관 기간(14일)으로 둔다.
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "ingest" {
  name                    = "vidi-ingest"
  sqs_managed_sse_enabled = true

  # 적재 한 번이 끝나기 전에 메시지가 다시 보이지 않도록 넉넉히 둔다.
  visibility_timeout_seconds = 300
  receive_wait_time_seconds  = 20

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.ingest_dlq.arn
    maxReceiveCount     = 5
  })
}

data "aws_caller_identity" "current" {}

data "aws_iam_policy_document" "ingest_queue" {
  statement {
    sid       = "AllowDataBucketNotification"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.ingest.arn]

    principals {
      type        = "Service"
      identifiers = ["s3.amazonaws.com"]
    }

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_s3_bucket.data.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_sqs_queue_policy" "ingest" {
  queue_url = aws_sqs_queue.ingest.id
  policy    = data.aws_iam_policy_document.ingest_queue.json
}

# 버킷당 하나만 둔다. 데이터 버킷에 알림을 더 걸 때는 이 리소스에 추가한다.
resource "aws_s3_bucket_notification" "data" {
  bucket = aws_s3_bucket.data.id

  queue {
    queue_arn     = aws_sqs_queue.ingest.arn
    events        = ["s3:ObjectCreated:*"]
    filter_prefix = "runs/"
    filter_suffix = "/${var.final_manifest_name}"
  }

  # S3가 알림을 저장할 때 큐에 보낼 수 있는지 확인한다.
  depends_on = [aws_sqs_queue_policy.ingest]
}

data "aws_iam_policy_document" "ec2_ingest_queue" {
  statement {
    sid = "ConsumeIngestQueue"
    actions = [
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
      "sqs:ChangeMessageVisibility",
    ]
    resources = [aws_sqs_queue.ingest.arn]
  }
}

resource "aws_iam_role_policy" "ec2_ingest_queue" {
  name   = "sqs-ingest"
  role   = aws_iam_role.ec2.id
  policy = data.aws_iam_policy_document.ec2_ingest_queue.json
}

output "ingest_queue_url" {
  description = "backend가 적재 메시지를 받을 SQS 큐 URL"
  value       = aws_sqs_queue.ingest.url
}
