locals {
  cluster = aws_ecs_cluster.main.name
  svc     = aws_ecs_service.app.name
  lb      = aws_lb.app.arn_suffix
  w = { type = "metric", width = 12, height = 6 }
}

resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = var.name
  dashboard_body = jsonencode({ widgets = [
    merge(local.w, { x = 0, y = 0, properties = { title = "Екземпляри: бажана і фактична кількість", region = var.region, view = "timeSeries", stat = "Maximum", period = 60,
      metrics = [["ECS/ContainerInsights", "DesiredTaskCount", "ClusterName", local.cluster, "ServiceName", local.svc],
    ["ECS/ContainerInsights", "RunningTaskCount", "ClusterName", local.cluster, "ServiceName", local.svc]] } }),
    merge(local.w, { x = 12, y = 0, properties = { title = "CPU сервісу, % (поріг масштабування 60, алерт 70)", region = var.region, view = "timeSeries", stat = "Average", period = 60,
      metrics     = [["AWS/ECS", "CPUUtilization", "ClusterName", local.cluster, "ServiceName", local.svc]],
      annotations = { horizontal = [{ label = "target 60", value = 60 }, { label = "alarm 70", value = 70 }] } } }),
    merge(local.w, { x = 0, y = 6, properties = { title = "Запити за хвилину", region = var.region, view = "timeSeries", stat = "Sum", period = 60,
    metrics = [["AWS/ApplicationELB", "RequestCount", "LoadBalancer", local.lb]] } }),
    merge(local.w, { x = 12, y = 6, properties = { title = "Латентність p95, с", region = var.region, view = "timeSeries", stat = "p95", period = 60,
    metrics = [["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", local.lb]] } }),
    merge(local.w, { x = 0, y = 12, properties = { title = "Відповіді 5xx", region = var.region, view = "timeSeries", stat = "Sum", period = 60,
    metrics = [["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "LoadBalancer", local.lb]] } }),
    merge(local.w, { x = 12, y = 12, properties = { title = "CPU бази даних (RDS), %", region = var.region, view = "timeSeries", stat = "Average", period = 60,
    metrics = [["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", aws_db_instance.db.identifier]] } }),
  ] })
}

resource "aws_sns_topic" "alerts" { name = "${var.name}-alerts" }

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email # після apply підтвердіть підписку за листом від AWS
}

resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  alarm_name          = "${var.name}-cpu-high"
  namespace           = "AWS/ECS"
  metric_name         = "CPUUtilization"
  dimensions          = { ClusterName = local.cluster, ServiceName = local.svc }
  statistic           = "Average"
  period              = 60
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  threshold           = 70
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn] # другий лист: повернення до норми
}

output "dashboard_url" {
  value = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards:name=${var.name}"
}
