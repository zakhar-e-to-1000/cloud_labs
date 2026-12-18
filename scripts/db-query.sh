#!/usr/bin/env bash
# Показує дані прямо з приватної RDS: разова Fargate-задача, результат у CloudWatch
set -euo pipefail
cd "$(dirname "$0")/../infra"
export AWS_REGION=eu-central-1
CODE="import main; print(main.query('SELECT r.name river, c.name city FROM rivers r JOIN river_cities rc ON rc.river_id=r.id JOIN cities c ON c.id=rc.city_id'))"
TASK=$(aws ecs run-task --cluster rivers --task-definition rivers --launch-type FARGATE \
  --network-configuration "awsvpcConfiguration={subnets=[$(terraform output -raw private_subnet)],securityGroups=[$(terraform output -raw app_sg)],assignPublicIp=DISABLED}" \
  --overrides "{\"containerOverrides\":[{\"name\":\"app\",\"command\":[\"python\",\"-c\",\"$CODE\"]}]}" \
  --query 'tasks[0].taskArn' --output text)
aws ecs wait tasks-stopped --cluster rivers --tasks "$TASK"
sleep 10
aws logs tail /ecs/rivers --log-stream-names "app/app/${TASK##*/}"
