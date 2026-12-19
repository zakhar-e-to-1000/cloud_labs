# Показує дані прямо з приватної RDS: разова Fargate-задача, результат у CloudWatch
$ErrorActionPreference = 'Stop'
$env:AWS_REGION = 'eu-central-1'
$subnet = terraform -chdir=infra output -raw private_subnet
$sg = terraform -chdir=infra output -raw app_sg
$code = "import main; print(main.query('SELECT r.name river, c.name city FROM rivers r JOIN river_cities rc ON rc.river_id=r.id JOIN cities c ON c.id=rc.city_id'))"
$json = ConvertTo-Json -Compress -Depth 6 -InputObject @{ containerOverrides = @(@{ name = 'app'; command = @('python', '-c', $code) }) }
$tmp = Join-Path $env:TEMP 'overrides.json'
[System.IO.File]::WriteAllText($tmp, $json)
$task = aws ecs run-task --cluster rivers --task-definition rivers --launch-type FARGATE `
  --network-configuration "awsvpcConfiguration={subnets=[$subnet],securityGroups=[$sg],assignPublicIp=DISABLED}" `
  --overrides "file://$tmp" --query 'tasks[0].taskArn' --output text
aws ecs wait tasks-stopped --cluster rivers --tasks $task
Start-Sleep 10
aws logs tail /ecs/rivers --log-stream-names "app/app/$($task.Split('/')[-1])"
