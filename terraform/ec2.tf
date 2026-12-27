# frontend, backend 컨테이너를 함께 띄우는 서버.
# 같은 사양에서 x86보다 싼 ARM(Graviton) t4g.small(2GB)을 쓴다.
# backend(JVM)와 nginx를 같이 올리기에 1GB는 빠듯하다.
# 이미지는 arm64로 빌드해야 한다(GitHub ARM 러너 ubuntu-24.04-arm).
data "aws_ssm_parameter" "al2023_ami" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

# 앱이 쓰는 권한(S3, SQS 등)은 각 리소스 파일에서 이 역할에 붙인다.
resource "aws_iam_role" "ec2" {
  name               = "vidi-ec2"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "ec2_ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2" {
  name = "vidi-ec2"
  role = aws_iam_role.ec2.name
}

resource "aws_instance" "app" {
  ami                         = data.aws_ssm_parameter.al2023_ami.value
  instance_type               = "t4g.small"
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.ec2.id]
  iam_instance_profile        = aws_iam_instance_profile.ec2.name
  associate_public_ip_address = true

  metadata_options {
    http_tokens = "required"
    # backend 컨테이너가 S3·SQS에 접근할 때 이 EC2 역할을 쓰므로 컨테이너에서 IMDS에 닿아야 한다(hop 2).
    # 같은 서버의 frontend, cloudflared 컨테이너도 역할을 받을 수 있다는 점은 감수한다.
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 30
    encrypted   = true
  }

  user_data = file("${path.module}/user_data.sh")

  tags = {
    Name = "vidi-app"
  }

  # 인터넷 경로가 생기기 전에 부팅하면 user_data의 Docker 설치가 실패하고 다시 실행되지 않는다.
  depends_on = [aws_route_table_association.public]

  lifecycle {
    # 새 AMI가 나오거나 스크립트를 고쳐도 서버를 교체하지 않는다.
    # 실행 중인 서버의 설정은 SSM으로 바꾼다.
    ignore_changes = [ami, user_data]
  }
}

output "app_instance_id" {
  description = "SSM 접속과 배포에 쓰는 EC2 인스턴스 ID"
  value       = aws_instance.app.id
}
