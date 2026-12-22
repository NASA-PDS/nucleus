variable "pds_data_source_names" {
  description = "Data source names, parallel to pds_data_source_node_names. Same lists as product-copy-completion-checker."
  type        = list(string)
}

variable "pds_data_source_node_names" {
  description = "PDS node name for each data source."
  type        = list(string)
}

variable "alert_email_addresses" {
  description = "Email addresses that get the alerts. Each must confirm the SNS subscription email."
  type        = list(string)
}

variable "file_save_queue_max_age_seconds" {
  description = "Alert when the oldest message in a file-save queue is older than this. The queue keeps messages 4 days."
  type        = number
}

variable "monthly_budget_limit_usd" {
  description = "Monthly cost budget in USD for budget_services. 0 turns the budget off."
  type        = number
}

variable "budget_services" {
  description = "Cost Explorer service names the budget counts. Empty counts the whole account."
  type        = list(string)
}

variable "tags" {
  description = "Tags for the resources."
  type        = map(string)
}
