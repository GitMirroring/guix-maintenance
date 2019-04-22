# CloudWatch

resource "aws_cloudwatch_metric_alarm" "alarm-estimated-charges-300-usd" {
  alarm_name = "alarm-estimated-charges-300-usd"
  alarm_description = "Estimated charges have exceeded 300 USD"
  namespace = "AWS/Billing"
  metric_name = "EstimatedCharges"
  statistic = "Maximum"
  period = "21600" # 6 hours
  evaluation_periods = "1"
  comparison_operator = "GreaterThanThreshold"
  threshold = "300"
  actions_enabled = true
  alarm_actions = ["${aws_sns_topic.guix-billing-alarms.arn}"]
  dimensions {
    Currency = "USD"
  }
}

resource "aws_cloudwatch_metric_alarm" "alarm-estimated-charges-285-usd" {
  alarm_name = "alarm-estimated-charges-285-usd"
  alarm_description = "Estimated charges have exceeded 285 USD"
  namespace = "AWS/Billing"
  metric_name = "EstimatedCharges"
  statistic = "Maximum"
  period = "21600" # 6 hours
  evaluation_periods = "1"
  comparison_operator = "GreaterThanThreshold"
  threshold = "285"
  actions_enabled = true
  alarm_actions = ["${aws_sns_topic.guix-billing-alarms.arn}"]
  dimensions {
    Currency = "USD"
  }
}

resource "aws_cloudwatch_metric_alarm" "alarm-estimated-charges-200-usd" {
  alarm_name = "alarm-estimated-charges-200-usd"
  alarm_description = "Estimated charges have exceeded 200 USD"
  namespace = "AWS/Billing"
  metric_name = "EstimatedCharges"
  statistic = "Maximum"
  period = "21600" # 6 hours
  evaluation_periods = "1"
  comparison_operator = "GreaterThanThreshold"
  threshold = "200"
  actions_enabled = true
  alarm_actions = ["${aws_sns_topic.guix-billing-alarms.arn}"]
  dimensions {
    Currency = "USD"
  }
}

resource "aws_cloudwatch_metric_alarm" "alarm-estimated-charges-185-usd" {
  alarm_name = "alarm-estimated-charges-185-usd"
  alarm_description = "Estimated charges have exceeded 185 USD"
  namespace = "AWS/Billing"
  metric_name = "EstimatedCharges"
  statistic = "Maximum"
  period = "21600" # 6 hours
  evaluation_periods = "1"
  comparison_operator = "GreaterThanThreshold"
  threshold = "185"
  actions_enabled = true
  alarm_actions = ["${aws_sns_topic.guix-billing-alarms.arn}"]
  dimensions {
    Currency = "USD"
  }
}
