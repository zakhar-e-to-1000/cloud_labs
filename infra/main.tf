terraform {
  required_version = ">= 1.9"
  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 6.0" }
    random = { source = "hashicorp/random", version = "~> 3.6" }
  }
}

provider "aws" {
  region = var.region
}

variable "region" { default = "eu-central-1" }
variable "name" { default = "rivers" }
variable "alert_email" { type = string }
variable "github_repo" {
  type        = string
  description = "owner/repo, а для репозиторіїв після 15.07.2026: owner@ID/repo@ID"
}

# Бюджет: створюється першим (terraform apply -target=aws_budgets_budget.monthly)
resource "aws_budgets_budget" "monthly" {
  name         = "${var.name}-monthly"
  budget_type  = "COST"
  limit_amount = "10"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"
  # рахувати витрати до вирахування кредитів
  cost_types {
    include_credit = false
  }
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
  }
}
