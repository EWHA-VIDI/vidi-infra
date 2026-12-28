resource "aws_db_subnet_group" "main" {
  name       = "vidi"
  subnet_ids = aws_subnet.private[*].id
}

# 기본 파라미터 그룹은 수정할 수 없어서 따로 만든다.
resource "aws_db_parameter_group" "main" {
  name   = "vidi-mysql84"
  family = "mysql8.4"

  # 클라이언트가 sslMode를 빠뜨려도 평문 연결을 받지 않는다.
  parameter {
    name  = "require_secure_transport"
    value = "1"
  }
}

# 마스터 비밀번호는 RDS가 Secrets Manager에 만들어 state에 남지 않는다.
resource "aws_db_instance" "main" {
  identifier     = "vidi"
  engine         = "mysql"
  engine_version = "8.4"
  instance_class = "db.t4g.micro"

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true

  # vidi-backend 이미지에 넣은 서울 리전 RDS CA와 맞춘다(sslMode=VERIFY_IDENTITY).
  ca_cert_identifier = "rds-ca-rsa2048-g1"

  db_name                     = "vidi"
  username                    = "vidi"
  manage_master_user_password = true

  db_subnet_group_name   = aws_db_subnet_group.main.name
  parameter_group_name   = aws_db_parameter_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  publicly_accessible    = false
  multi_az               = false

  # 자동 백업은 DB 크기만큼은 무료라 하루치만 둔다(VIDI-100 완료 조건).
  backup_retention_period    = 1
  auto_minor_version_upgrade = true

  deletion_protection = true
  # 졸업 프로젝트용이라 지울 때 유료로 남는 최종 스냅샷을 만들지 않는다.
  skip_final_snapshot = true
}

output "db_endpoint" {
  description = "backend의 DB 접속 주소"
  value       = aws_db_instance.main.address
}

output "db_master_secret_arn" {
  description = "마스터 비밀번호가 들어 있는 Secrets Manager 비밀"
  value       = aws_db_instance.main.master_user_secret[0].secret_arn
}
