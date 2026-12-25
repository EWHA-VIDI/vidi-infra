# 계정에 있는 다른 RDS는 다른 프로젝트 것이라 쓰지 않는다.
# 비용을 줄이려고 단일 AZ, 가장 작은 인스턴스로 둔다.
resource "aws_db_subnet_group" "main" {
  name       = "vidi"
  subnet_ids = aws_subnet.private[*].id
}

# 마스터 비밀번호는 RDS가 Secrets Manager에 만들고 돌린다. 코드와 state에 남지 않는다.
resource "aws_db_instance" "main" {
  identifier     = "vidi"
  engine         = "mysql"
  engine_version = "8.4"
  instance_class = "db.t4g.micro"

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true

  db_name                     = "vidi"
  username                    = "vidi"
  manage_master_user_password = true

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  publicly_accessible    = false
  multi_az               = false

  # 백업 보관 기간은 운영 설정(VIDI-100)에서 정한다.
  backup_retention_period    = 1
  auto_minor_version_upgrade = true

  deletion_protection       = true
  skip_final_snapshot       = false
  final_snapshot_identifier = "vidi-final"
}

output "db_endpoint" {
  description = "backend의 DB 접속 주소"
  value       = aws_db_instance.main.address
}

output "db_master_secret_arn" {
  description = "마스터 비밀번호가 들어 있는 Secrets Manager 비밀"
  value       = aws_db_instance.main.master_user_secret[0].secret_arn
}
