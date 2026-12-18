resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

resource "aws_iam_role" "github" {
  name = "${var.name}-github-deploy"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
      Condition = { StringEquals = {
        "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
        "token.actions.githubusercontent.com:sub" = "repo:${var.github_repo}:ref:refs/heads/main"
      } }
    }]
  })
}

resource "aws_iam_role_policy" "github" {
  role = aws_iam_role.github.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Resource = "*",
      Action = ["ecr:GetAuthorizationToken", "ecs:DescribeTaskDefinition", "ecs:RegisterTaskDefinition"] },
      { Effect = "Allow", Resource = aws_ecr_repository.app.arn,
        Action = ["ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"] },
      { Effect = "Allow", Resource = aws_ecs_service.app.id, Action = ["ecs:UpdateService", "ecs:DescribeServices"] },
      { Effect = "Allow", Resource = aws_iam_role.exec.arn, Action = "iam:PassRole" }
    ]
  })
}

output "url" { value = "http://${aws_lb.app.dns_name}" }
output "github_role_arn" { value = aws_iam_role.github.arn }
output "private_subnet" { value = aws_subnet.s[2].id }
output "app_sg" { value = aws_security_group.app.id }
