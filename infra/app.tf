resource "aws_ecr_repository" "app" {
  name         = var.name
  force_delete = true
}

# Перший образ, щоб один terraform apply одразу дав робочий сервіс.
# Потрібні запущений Docker Desktop і AWS CLI. Команди виконує PowerShell (є у Windows).
resource "terraform_data" "bootstrap_image" {
  triggers_replace = aws_ecr_repository.app.arn
  provisioner "local-exec" {
    interpreter = ["powershell", "-NoProfile", "-NonInteractive", "-Command"]
    command     = <<-CMD
      $ErrorActionPreference = 'Stop'
      $pw = (aws ecr get-login-password --region ${var.region} | Out-String).Trim()
      if ($LASTEXITCODE -ne 0) { exit 1 }
      docker login -u AWS -p $pw ${split("/", aws_ecr_repository.app.repository_url)[0]}
      if ($LASTEXITCODE -ne 0) { exit 1 }
      docker build --platform linux/amd64 -t ${aws_ecr_repository.app.repository_url}:bootstrap "${path.module}/../app"
      if ($LASTEXITCODE -ne 0) { exit 1 }
      docker push ${aws_ecr_repository.app.repository_url}:bootstrap
      if ($LASTEXITCODE -ne 0) { exit 1 }
    CMD
  }
}

# Ревізії, які створив CI, Terraform не знає: прибираємо їх під час destroy
resource "terraform_data" "task_cleanup" {
  input = { family = var.name, region = var.region }
  provisioner "local-exec" {
    when        = destroy
    interpreter = ["powershell", "-NoProfile", "-NonInteractive", "-Command"]
    command     = <<-CMD
      $ErrorActionPreference = 'Stop'
      $arns = aws ecs list-task-definitions --family-prefix ${self.input.family} --region ${self.input.region} --query 'taskDefinitionArns[]' --output text
      if ($LASTEXITCODE -ne 0) { exit 1 }
      foreach ($a in ($arns -split '\s+')) {
        if ($a -like 'arn:*') {
          aws ecs deregister-task-definition --task-definition $a --region ${self.input.region} | Out-Null
          aws ecs delete-task-definitions --task-definitions $a --region ${self.input.region} | Out-Null
        }
      }
    CMD
  }
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/${var.name}"
  retention_in_days = 7
}

resource "aws_iam_role" "exec" {
  name = "${var.name}-task-exec"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "ecs-tasks.amazonaws.com" } }]
  })
}
resource "aws_iam_role_policy_attachment" "exec" {
  role       = aws_iam_role.exec.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}
resource "aws_iam_role_policy" "exec_secret" {
  role = aws_iam_role.exec.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "ssm:GetParameters", Resource = aws_ssm_parameter.db_url.arn }]
  })
}

resource "aws_lb" "app" {
  name               = var.name
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = [aws_subnet.s[0].id, aws_subnet.s[1].id]
}
resource "aws_lb_target_group" "app" {
  name                 = var.name
  port                 = 8000
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = aws_vpc.main.id
  deregistration_delay = 30
  health_check {
    path    = "/health"
    matcher = "200"
  }
}
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.app.arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

resource "aws_ecs_cluster" "main" {
  name = var.name
  setting {
    name  = "containerInsights" # метрики RunningTaskCount / DesiredTaskCount для дашборда
    value = "enabled"
  }
}

resource "aws_ecs_task_definition" "app" {
  family                   = var.name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = 512
  execution_role_arn       = aws_iam_role.exec.arn
  container_definitions = jsonencode([{
    name         = "app"
    image        = "${aws_ecr_repository.app.repository_url}:bootstrap"
    essential    = true
    portMappings = [{ containerPort = 8000, protocol = "tcp" }]
    environment  = [{ name = "REDIS_URL", value = "redis://${aws_elasticache_cluster.redis.cache_nodes[0].address}:6379/0" }]
    secrets      = [{ name = "DATABASE_URL", valueFrom = aws_ssm_parameter.db_url.arn }]
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.app.name
        "awslogs-region"        = var.region
        "awslogs-stream-prefix" = "app"
      }
    }
  }])
}

resource "aws_ecs_service" "app" {
  name            = var.name
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.app.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  health_check_grace_period_seconds = 60
  wait_for_steady_state             = true

  network_configuration {
    subnets          = [aws_subnet.s[2].id, aws_subnet.s[3].id]
    security_groups  = [aws_security_group.app.id]
    assign_public_ip = false
  }
  load_balancer {
    target_group_arn = aws_lb_target_group.app.arn
    container_name   = "app"
    container_port   = 8000
  }
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }
  # образ далі оновлює CI/CD
  # образ оновлює CI/CD, кількість задач — autoscaling
  lifecycle { ignore_changes = [task_definition, desired_count] }

  depends_on = [
    terraform_data.bootstrap_image, terraform_data.task_cleanup, aws_lb_listener.http,
    aws_route_table_association.a, aws_iam_role_policy.exec_secret, aws_iam_role_policy_attachment.exec,
    aws_vpc_security_group_egress_rule.app_https, aws_vpc_security_group_egress_rule.app_to_db,
    aws_vpc_security_group_ingress_rule.db_from_app, aws_vpc_security_group_ingress_rule.app_from_alb,
    aws_vpc_security_group_egress_rule.alb_to_app, aws_vpc_security_group_egress_rule.app_to_redis,
  ]
}
