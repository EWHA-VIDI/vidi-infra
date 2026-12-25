# NAT Gateway를 두지 않는다. EC2는 Public Subnet에서 공인 IP로 나가고,
# RDS는 Private Subnet에서 밖으로 나갈 일이 없다.
# 같은 계정의 다른 프로젝트 VPC(10.0.0.0/16)와 겹치지 않게 잡는다.
resource "aws_vpc" "main" {
  cidr_block           = "10.20.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "vidi"
  }
}

data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  # RDS 서브넷 그룹은 AZ 두 개가 필요하다. EC2는 첫 번째 AZ에만 둔다.
  azs = slice(data.aws_availability_zones.available.names, 0, 2)
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "vidi"
  }
}

resource "aws_subnet" "public" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.20.0.0/24"
  availability_zone = local.azs[0]

  tags = {
    Name = "vidi-public"
  }
}

resource "aws_subnet" "private" {
  count = 2

  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.20.${count.index + 10}.0/24"
  availability_zone = local.azs[count.index]

  tags = {
    Name = "vidi-private-${count.index}"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "vidi-public"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# 밖으로 나가는 경로가 없다.
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "vidi-private"
  }
}

resource "aws_route_table_association" "private" {
  count = 2

  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private.id
}

# S3 트래픽을 인터넷 대신 VPC 안에서 보낸다. 요금이 없다.
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.ap-northeast-2.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.public.id, aws_route_table.private.id]

  tags = {
    Name = "vidi-s3"
  }
}

# SSH는 열지 않는다. 접속은 SSM으로 한다.
resource "aws_security_group" "ec2" {
  name        = "vidi-ec2"
  description = "VIDI app server"
  vpc_id      = aws_vpc.main.id
}

# HTTPS 방식(서버 인증서, Cloudflare Tunnel)은 VIDI-141에서 정한다.
# Tunnel을 쓰면 두 인바운드 규칙을 지운다.
resource "aws_vpc_security_group_ingress_rule" "ec2_http" {
  security_group_id = aws_security_group.ec2.id
  description       = "HTTP"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_ingress_rule" "ec2_https" {
  security_group_id = aws_security_group.ec2.id
  description       = "HTTPS"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "ec2_all" {
  security_group_id = aws_security_group.ec2.id
  description       = "All outbound"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_security_group" "rds" {
  name        = "vidi-rds"
  description = "VIDI MySQL, from app server only"
  vpc_id      = aws_vpc.main.id
}

resource "aws_vpc_security_group_ingress_rule" "rds_from_ec2" {
  security_group_id            = aws_security_group.rds.id
  description                  = "MySQL from app server"
  ip_protocol                  = "tcp"
  from_port                    = 3306
  to_port                      = 3306
  referenced_security_group_id = aws_security_group.ec2.id
}
