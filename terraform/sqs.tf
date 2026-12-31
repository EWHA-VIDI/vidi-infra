
# 수집기도 runs/ 아래에 manifest.json을 올려서 다른 이름을 쓴다. 바꾸면 vidi-data와 vidi-backend도 같이 바꾼다.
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

  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "ingest" {
  name                    = "vidi-ingest"
  sqs_managed_sse_enabled = true

  # 적재 한 번보다 길게 둔다.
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

# 버킷당 하나만 둘 수 있어 알림을 더 걸 때는 여기에 추가한다.
resource "aws_s3_bucket_notification" "data" {
  bucket = aws_s3_bucket.data.id

  queue {
    queue_arn     = aws_sqs_queue.ingest.arn
    events        = ["s3:ObjectCreated:*"]
    filter_prefix = "runs/"
    filter_suffix = "/${var.final_manifest_name}"
  }

  # S3가 알림을 저장할 때 큐 권한을 확인한다.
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
