resource "random_password" "db" {
  length  = 24
  special = false
}

resource "aws_db_subnet_group" "db" {
  name       = var.name
  subnet_ids = [aws_subnet.s[2].id, aws_subnet.s[3].id]
}

resource "aws_db_instance" "db" {
  identifier              = var.name
  engine                  = "postgres"
  engine_version          = "17"
  instance_class          = "db.t4g.micro"
  allocated_storage       = 20
  storage_encrypted       = true
  db_name                 = "rivers"
  username                = "rivers"
  password                = random_password.db.result
  db_subnet_group_name    = aws_db_subnet_group.db.name
  vpc_security_group_ids  = [aws_security_group.db.id]
  publicly_accessible     = false
  multi_az                = false
  backup_retention_period = 1
  skip_final_snapshot     = true
}

resource "aws_ssm_parameter" "db_url" {
  name  = "/${var.name}/database_url"
  type  = "SecureString"
  value = "postgresql://rivers:${random_password.db.result}@${aws_db_instance.db.address}:5432/rivers?sslmode=require"
}
