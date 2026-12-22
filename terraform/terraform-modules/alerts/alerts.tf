# Email alerts for problems that can go unnoticed for days on an unattended
# run: files that failed to save (DLQ), files waiting too long to be saved
# (the main queue keeps messages only 4 days), and cost.
#
# Queue names are built from the same pattern as in
# product-copy-completion-checker, not taken from its outputs, so this module
# can be applied on its own:
#   terraform apply -target=module.alerts

locals {
  data_sources = {
    for i, name in var.pds_data_source_names :
    "${var.pds_data_source_node_names[i]}-${name}" => {
      file_save_queue = "pds-nucleus-file-save-${name}-${var.pds_data_source_node_names[i]}"
      dlq             = "pds-nucleus-file-save-dlq-${name}-${var.pds_data_source_node_names[i]}"
    }
  }
}

resource "aws_sns_topic" "alerts" {
  name = "pds-nucleus-alerts"
  tags = var.tags
}

# Each address gets a confirmation email and receives nothing until the link
# in it is clicked.
resource "aws_sns_topic_subscription" "email" {
  for_each  = toset(var.alert_email_addresses)
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = each.value
}

# Messages in the DLQ are files that were never saved to the database. The
# DLQ keeps them 14 days, after which they are lost.
resource "aws_cloudwatch_metric_alarm" "dlq_not_empty" {
  for_each = local.data_sources

  alarm_name        = "pds-nucleus-dlq-not-empty-${each.key}"
  alarm_description = "Files failed to save to the database and are in ${each.value.dlq}. They are deleted after 14 days. Check the pds-nucleus-s3-watch-${each.key} Lambda log, then redrive the DLQ once the cause is fixed."
  namespace         = "AWS/SQS"
  metric_name       = "ApproximateNumberOfMessagesVisible"
  dimensions        = { QueueName = each.value.dlq }

  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  # SQS stops sending metrics for a queue that has been empty for a while.
  treat_missing_data = "notBreaching"

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]
  tags          = var.tags
}

# The file-save queue keeps messages only 4 days. Messages that expire there
# never reach the DLQ, so the DLQ alarm would not catch them.
resource "aws_cloudwatch_metric_alarm" "file_save_queue_old_messages" {
  for_each = local.data_sources

  alarm_name        = "pds-nucleus-file-save-queue-old-${each.key}"
  alarm_description = "The oldest message in ${each.value.file_save_queue} is over ${var.file_save_queue_max_age_seconds / 3600} hours old. The queue keeps messages 4 days, then deletes them. Check the pds-nucleus-s3-watch-${each.key} Lambda (errors, throttles)."
  namespace         = "AWS/SQS"
  metric_name       = "ApproximateAgeOfOldestMessage"
  dimensions        = { QueueName = each.value.file_save_queue }

  statistic           = "Maximum"
  period              = 900
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.file_save_queue_max_age_seconds
  treat_missing_data  = "notBreaching"

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]
  tags          = var.tags
}

# Monthly cost of the services the pipeline scales with. Budgets emails the
# addresses directly (no SNS topic policy needed). Cost data lags about a day.
resource "aws_budgets_budget" "monthly_cost" {
  count = var.monthly_budget_limit_usd > 0 ? 1 : 0

  name         = "pds-nucleus-monthly-cost"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_limit_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  dynamic "cost_filter" {
    for_each = length(var.budget_services) > 0 ? [1] : []
    content {
      name   = "Service"
      values = var.budget_services
    }
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = var.alert_email_addresses
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = var.alert_email_addresses
  }

  tags = var.tags

  lifecycle {
    precondition {
      condition     = length(var.alert_email_addresses) > 0
      error_message = "Set alert_email_addresses: a budget needs at least one address to notify."
    }
  }
}
