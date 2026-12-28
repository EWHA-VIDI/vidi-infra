# bootstrap이 만든 권한 경계. 이 레포의 IAM 역할과 사용자는 모두 이 경계를 단다.
# 경계가 없으면 Terraform Cloud 역할이 IAM 리소스를 만들 수 없다.
data "aws_iam_policy" "boundary" {
  name = "vidi-boundary"
}
