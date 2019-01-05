# CloudWatch

resource "aws_cloudwatch_metric_alarm" "alarm-estimated-charges-150-usd" {
  alarm_name = "alarm-estimated-charges-150-usd"
  alarm_description = "Estimated charges have exceeded 150 USD"
  namespace = "AWS/Billing"
  metric_name = "EstimatedCharges"
  statistic = "Maximum"
  period = "21600" # 6 hours
  evaluation_periods = "1"
  comparison_operator = "GreaterThanThreshold"
  threshold = "150"
  actions_enabled = true
  alarm_actions = ["${aws_sns_topic.guix-billing-alarms.arn}"]
  dimensions {
    Currency = "USD"
  }
}

resource "aws_cloudwatch_metric_alarm" "alarm-estimated-charges-140-usd" {
  alarm_name = "alarm-estimated-charges-140-usd"
  alarm_description = "Estimated charges have exceeded 140 USD"
  namespace = "AWS/Billing"
  metric_name = "EstimatedCharges"
  statistic = "Maximum"
  period = "21600" # 6 hours
  evaluation_periods = "1"
  comparison_operator = "GreaterThanThreshold"
  threshold = "140"
  actions_enabled = true
  alarm_actions = ["${aws_sns_topic.guix-billing-alarms.arn}"]
  dimensions {
    Currency = "USD"
  }
}

resource "aws_cloudwatch_metric_alarm" "alarm-estimated-charges-100-usd" {
  alarm_name = "alarm-estimated-charges-100-usd"
  alarm_description = "Estimated charges have exceeded 100 USD"
  namespace = "AWS/Billing"
  metric_name = "EstimatedCharges"
  statistic = "Maximum"
  period = "21600" # 6 hours
  evaluation_periods = "1"
  comparison_operator = "GreaterThanThreshold"
  threshold = "100"
  actions_enabled = true
  alarm_actions = ["${aws_sns_topic.guix-billing-alarms.arn}"]
  dimensions {
    Currency = "USD"
  }
}

resource "aws_cloudwatch_metric_alarm" "alarm-free-tier-exceeded" {
  alarm_name = "alarm-free-tier-exceeded"
  alarm_description = "Free tier exceeded - further usage will cost money"
  namespace = "AWS/Billing"
  metric_name = "EstimatedCharges"
  statistic = "Maximum"
  period = "21600" # 6 hours
  evaluation_periods = "1"
  comparison_operator = "GreaterThanThreshold"
  threshold = "0"
  actions_enabled = true
  alarm_actions = ["${aws_sns_topic.guix-billing-alarms.arn}"]
  dimensions {
    Currency = "USD"
  }
}
