variable "permission_boundary_for_iam_roles" {
  type      = string
  sensitive = true
}

variable "rds_cluster_id" {
  type      = string
  sensitive = true
}

variable "database_name" {
  type      = string
  sensitive = true
}

variable "database_port" {
  type      = string
  sensitive = true
}

variable "database_user" {
  default   = "pds_nucleus_user"
  type      = string
  sensitive = true
}

variable "nucleus_security_group_id" {
  description = "PDS Nucleus Security Group ID"
  type        = string
  sensitive   = true
}

variable "database_creds_secret" {
  description = "PDS Nucleus database secret name in secret manager"
  default     = "pds/nucleus/database/creds"
  type        = string
  sensitive   = true
}

variable "vpc_id" {
  description = "VPC ID"
  type        = string
  sensitive   = true
}

variable "pds_nucleus_default_airflow_dag_id" {
  description = "PDS Nucleus Default Airflow DAG ID"
  type        = string
  sensitive   = true
}

variable "subnet_ids" {
  description = "Comma Separated List of Subnet IDs"
  type        = list(string)
  sensitive   = true
}

variable "database_availability_zones" {
  description = "Comma Separated List of Availability Zones for Database"
  type        = list(string)
  sensitive   = true
}

variable "pds_node_names" {
  description = "List of unique PDS Node Names. Drives IAM role creation upstream and any per-node (shared-across-data-sources) config — DO NOT change ordering/length without coordinating with the IAM module."
  type        = list(string)
  sensitive   = true

  validation {
    condition     = length(distinct(var.pds_node_names)) == length(var.pds_node_names)
    error_message = "pds_node_names must contain unique values; entries are used as map keys."
  }
}

variable "pds_data_source_names" {
  description = "List of data source identifiers, one entry per data source (e.g. 'backlog', 'realtime'). A single PDS node can have multiple data sources, each getting its own S3 staging bucket/SQS queue/Lambda pair, while sharing the node's IAM role."
  type        = list(string)
}

variable "pds_data_source_node_names" {
  description = "PDS node name for each data source, parallel array to pds_data_source_names (index i is the node that data source i belongs to). Used only to look up the node's existing IAM role/DB/OpenSearch config — never to create new IAM."
  type        = list(string)

  validation {
    condition     = length(var.pds_data_source_node_names) == length(var.pds_data_source_names)
    error_message = "pds_data_source_node_names must have exactly one entry per data source."
  }

  validation {
    condition = alltrue([
      for node in var.pds_data_source_node_names :
      contains(var.pds_node_names, node)
    ])
    error_message = "Every pds_data_source_node_names entry must appear in pds_node_names."
  }
}

variable "pds_archive_bucket_names" {
  description = "List of PDS archive buckets"
  type        = list(string)
  sensitive   = true
}

variable "pds_nucleus_opensearch_url" {
  description = "List of PDS Nucleus OpenSearch URL"
  type        = string
  sensitive   = true
}

variable "pds_registry_search_url_prefix" {
  description = "Prefix of the public PDS registry search API; the Lambda appends a lidvid to build a per-product lookup URL, and passes this same prefix through to each DAG run's conf for the Airflow registry-verification check."
  type        = string
}

variable "pds_nucleus_opensearch_registry_names" {
  description = "List of PDS Nucleus OpenSearch Registry Names"
  type        = list(string)
  sensitive   = true
}

variable "pds_nucleus_opensearch_credential_relative_url" {
  description = "List of PDS Nucleus OpenSearch Credential Relative URL"
  type        = string
  sensitive   = true
}

variable "pds_nucleus_harvest_replace_prefix_with_list" {
  description = "List of PDS Nucleus Harvest Replace Prefix With, one entry per data source (parallel to pds_data_source_names)"
  type        = list(string)

  validation {
    condition     = length(var.pds_nucleus_harvest_replace_prefix_with_list) == length(var.pds_data_source_names)
    error_message = "pds_nucleus_harvest_replace_prefix_with_list must have exactly one entry per pds_data_source_names entry."
  }
}

variable "pds_nucleus_harvest_replace_prefix_list" {
  description = "List of mount path prefixes to replace in harvest config, one per data source (e.g. /mnt/data/pds-img-staging-dev/lroc)"
  type        = list(string)

  validation {
    condition     = length(var.pds_nucleus_harvest_replace_prefix_list) == length(var.pds_data_source_names)
    error_message = "pds_nucleus_harvest_replace_prefix_list must have exactly one entry per pds_data_source_names entry."
  }
}

variable "pds_nucleus_staging_bucket_name_postfix" {
  description = "The postfix of the name of the S3 staging bucket to receive data to be processed"
  default     = "staging-<venue-name>"
  type        = string
  sensitive   = true
}

variable "pds_nucleus_config_bucket_name_postfix" {
  description = "The postfix of the namer of the PDS Nucleus Configuration S3 Bucket"
  default     = "config--<venue-name>"
  type        = string
  sensitive   = true
}

variable "airflow_env_name" {
  description = "PDS Nucleus Airflow Env Name"
  type        = string
  sensitive   = true
}

variable "product_batch_size" {
  description = "Size of the product batch to send to Nucleus DAG to process per given DAG invocation. Kept in sync with the PRODUCT_BATCH_SIZE fallback default in pds-nucleus-product-completion-checker.py. Increasing this significantly may hit RDS Data API response size (~1 MiB) and statement/parameter size limits used by the IN (:p0 ... :pN) clauses in mark_products_* and archive_completed_products; load-test before raising."
  default     = 500
  type        = number
}

variable "drain_loop_pacing_seconds" {
  description = "Delay, in seconds, between successive batch dispatches within one completion-checker invocation's drain loop. Kept in sync with the DRAIN_LOOP_PACING_SECONDS fallback default in pds-nucleus-product-completion-checker.py. Exists so a large backlog can't fire DAG triggers (and the ECS task-launch/poll traffic each one starts) back-to-back with no pacing; lower with caution."
  default     = 1
  type        = number
}

variable "region" {
  description = "AWS Region"
  type        = string
}

variable "pds_nucleus_lambda_execution_role_arns" {
  description = "List of PDS Nucleus lambda execution role ARNs"
  type        = list(string)
  sensitive   = true
}

variable "lambda_runtime" {
  description = "Lambda runtime"
  type        = string
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
}

variable "aws_rds_cluster_engine_version" {
  description = "RDS Cluster Engine Version"
  default     = "8.0.mysql_aurora.3.10.3"
  type        = string
}
