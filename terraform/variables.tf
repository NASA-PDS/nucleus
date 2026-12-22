variable "venue" {
  description = "Venue"
  type        = string
  default     = "dev"
}

variable "region" {
  description = "Region"
  type        = string
  default     = "us-west-2"
}

variable "vpc_id" {
  description = "VPC ID"
  type        = string
  sensitive   = true
}

variable "vpc_cidr" {
  description = "VPC CIDR for MWAA"
  type        = string
  sensitive   = true
}

variable "subnet_ids" {
  description = "Exactly two private subnet IDs in different Availability Zones (MWAA requires two, and the S3 Files mount targets are created in these two)"
  type        = list(string)
  sensitive   = true

  # ECS tasks run in any of these subnets, and S3 Files mount targets exist
  # only in subnet_ids[0] and [1]. A third subnet would get tasks with no
  # mount target.
  validation {
    condition     = length(var.subnet_ids) == 2
    error_message = "subnet_ids must contain exactly two subnets (in different Availability Zones)."
  }
}

variable "auth_alb_subnet_ids" {
  description = "Auth ALB Subnet IDs"
  type        = list(string)
  sensitive   = true
}

variable "database_availability_zones" {
  description = "Comma Separated List of Availability Zones for Database"
  type        = list(string)
  sensitive   = true
}

variable "permission_boundary_for_iam_roles" {
  description = "Permission boundary to be used when creating IAM roles"
  type        = string
  sensitive   = true
}

variable "permission_boundary_for_iam_roles_arn" {
  description = "ARN of Permission boundary to be used when creating IAM roles"
  type        = string
  sensitive   = true
}

variable "mwaa_dag_s3_bucket_name" {
  description = "The name of the S3 bucket containing MWAA DAG files"
  type        = string
  sensitive   = true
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

variable "pds_shared_logs_bucket_name" {
  description = "The name of the PDS shared logs bucket"
  type        = string
  sensitive   = true
}

variable "pds_node_names" {
  description = "List of unique PDS Node Names. Drives IAM role creation (module.iam) — DO NOT change ordering/length without coordinating with the IAM module."
  type        = list(string)
  sensitive   = true

  validation {
    condition     = length(distinct(var.pds_node_names)) == length(var.pds_node_names)
    error_message = "pds_node_names must contain unique values; entries are used as map keys."
  }
}

variable "pds_data_source_names" {
  description = "List of data source identifiers, one entry per data source (e.g. 'backlog', 'realtime'). A single PDS node can have multiple data sources, each getting its own S3 config bucket/SQS queue/Lambda pair, while sharing the node's IAM role and staging bucket."
  type        = list(string)
}

variable "pds_data_source_node_names" {
  description = "PDS node name for each data source, parallel array to pds_data_source_names (index i is the node that data source i belongs to)."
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
  description = "List of PDS Nucleus OpenSearch URLS (for each PDS Node)"
  type        = string
  sensitive   = true
}

variable "pds_nucleus_opensearch_registry_names" {
  description = "List of PDS Nucleus OpenSearch Registry Names (for each PDS Node)"
  type        = list(string)
  sensitive   = true
}


variable "pds_nucleus_opensearch_credential_relative_url" {
  description = "List of PDS Nucleus OpenSearch Credential Relative URLs (for each PDS Node)"
  type        = string
  sensitive   = true
}

variable "pds_nucleus_opensearch_cognito_identity_pool_ids" {
  description = "List of Opensearch Cognito Identity Pool IDs (for each PDS Node)"
  type        = list(string)
  sensitive   = true
}

variable "pds_nucleus_opensearch_collection_arns" {
  type        = list(string)
  description = "List of PDS OpenSearch Collection ARNs (for each PDS Node)"
  sensitive   = true
}

variable "pds_registry_search_url_prefix" {
  description = "Prefix of the public PDS registry search API, used to build a per-product lookup URL by appending a lidvid (e.g. \"https://pds.mcp.nasa.gov/api/search/1/products/\" + lidvid). Passed to the product-completion-checker Lambda and from there into each DAG run's conf, so the Airflow registry-verification check and the registry_url stored per product both use this same, Terraform-configured value instead of a constant duplicated in the DAG template."
  type        = string
  default     = "https://pds.mcp.nasa.gov/api/search/1/products/"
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
  description = "List of mount path prefixes to replace in harvest config, one per data source: /mnt/data/<staging bucket name>[/<subpath>], where the node's staging bucket is mounted (e.g. /mnt/data/pds-img-staging-dev/lroc). Required: must have one entry per pds_data_source_names entry, or the product-copy-completion-checker Lambda will fail with an index-out-of-range error at apply/runtime."
  type        = list(string)

  validation {
    condition     = length(var.pds_nucleus_harvest_replace_prefix_list) == length(var.pds_data_source_names)
    error_message = "pds_nucleus_harvest_replace_prefix_list must have exactly one entry per pds_data_source_names entry."
  }

  # Each prefix must sit under its node's staging mount, /mnt/data/<node>-<staging postfix>,
  # or harvest won't rewrite the file paths and publishes wrong URLs. Plain string
  # comparison, not a regex, so dots in a bucket name are matched literally.
  validation {
    condition = alltrue([
      for i, prefix in var.pds_nucleus_harvest_replace_prefix_list :
      try(
        prefix == "/mnt/data/${lower(replace(var.pds_data_source_node_names[i], "_", "-"))}-${var.pds_nucleus_staging_bucket_name_postfix}" ||
        startswith(prefix, "/mnt/data/${lower(replace(var.pds_data_source_node_names[i], "_", "-"))}-${var.pds_nucleus_staging_bucket_name_postfix}/"),
        false
      )
    ])
    error_message = "Each pds_nucleus_harvest_replace_prefix_list entry must start with /mnt/data/<node>-<pds_nucleus_staging_bucket_name_postfix> for its data source's node (pds_data_source_node_names), the path where that node's staging bucket is mounted."
  }
}

variable "aws_secretmanager_key_arn" {
  description = "The ARN of aws/secretsmanager key"
  type        = string
  sensitive   = true
}


# ---------------------------------------------
# Default values that are unchanged usually
# ---------------------------------------------
variable "airflow_env_name" {
  description = "PDS Nucleus Airflow Env Name"
  default     = "pds-nucleus-airflow-env"
  type        = string
}

variable "pds_nucleus_ecs_cluster_name" {
  description = "The name of the PDS Nucleus ECS cluster"
  type        = string
  default     = "pds-nucleus-ecs"
}

variable "pds_registry_loader_harvest_cloudwatch_logs_group" {
  description = "PDS Registry Loader Harvest Cloudwatch Logs Group"
  type        = string
  default     = "/pds/ecs/harvest"
}

variable "pds_registry_loader_harvest_version" {
  description = "Git ref (branch, tag or commit SHA) of NASA-PDS/registry-loader to build the harvest image from"
  type        = string
  default     = "main"
  # Interpolated into the generated deploy script, so allow only git ref
  # characters (no shell metacharacters).
  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9._/-]{0,199}$", var.pds_registry_loader_harvest_version)) && !strcontains(var.pds_registry_loader_harvest_version, "..")
    error_message = "pds_registry_loader_harvest_version must be a branch, tag or commit SHA using only letters, digits, '.', '_', '-' and '/'."
  }
}

variable "pds_validate_version" {
  description = "Docker image version tag for nasapds/validate"
  type        = string
  default     = "latest"
  # Interpolated into the generated deploy script, so allow only Docker tag
  # characters (no shell metacharacters).
  validation {
    condition     = can(regex("^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$", var.pds_validate_version))
    error_message = "pds_validate_version must be a Docker image tag: letters, digits, '_', '.' and '-' (max 128 characters)."
  }
}

variable "pds_validate_cloudwatch_logs_group" {
  description = "PDS Validate Cloudwatch Logs Group"
  type        = string
  default     = "/pds/ecs/validate"
}

variable "pds_validate_ref_cloudwatch_logs_group" {
  description = "PDS Validate Ref Cloudwatch Logs Group"
  type        = string
  default     = "/pds/ecs/validate-ref"
}

variable "pds_nucleus_config_init_cloudwatch_logs_group" {
  description = "PDS Nucleus Config Init CloudWatch Logs Group"
  type        = string
  default     = "/pds/ecs/pds-nucleus-config-init"
}

variable "pds_nucleus_s3_to_efs_copy_cloudwatch_logs_group" {
  description = "PDS Nucleus S3 to EFS CopyCloudWatch Logs Group"
  type        = string
  default     = "/pds/ecs/pds-nucleus-s3-to-efs-copy"
}

variable "database_port" {
  description = "PDS Database Port"
  type        = string
  default     = "3306"
}

variable "cognito_user_pool_id" {
  description = "Cognito user pool ID"
  type        = string
  sensitive   = true
}

variable "cognito_user_pool_domain" {
  description = "Cognito user pool domain"
  type        = string
  default     = "pds-registry"
  sensitive   = true
}

variable "auth_alb_name" {
  description = "Auth ALB Name"
  default     = "pds-nucleus"
  type        = string
  sensitive   = true
}

variable "auth_alb_dns_name_ssm_param" {
  description = "SSM parameter to hold the Auth ALB dns name"
  default     = "/pds/nucleus/auth-load-balancer-domain"
  type        = string
  sensitive   = true
}

variable "auth_alb_listener_port" {
  description = "Auth ALB Listener Port"
  default     = "443"
  type        = string
  sensitive   = true
}

variable "auth_alb_listener_certificate_arn" {
  description = "Auth ALB Listener Certificate ARN"
  type        = string
  sensitive   = true
}

variable "nucleus_cloudfront_origin_hostname" {
  description = "Hostname of the Nucleus Cloudfront origin (E.g: pds-sit.mcp.nasa.gov)"
  type        = string
}

variable "aws_elb_account_id_for_the_region" {
  description = "Standard AWS ELB Account ID for the related region"
  type        = string
  sensitive   = true
}

variable "pds_nucleus_auth_alb_function_name" {
  description = "PDS Nucleus Auth ALB Function name"
  default     = "pds_nucleus_alb_auth"
  type        = string
  sensitive   = true
}

variable "rds_cluster_id" {
  default   = "pdsnucleus"
  type      = string
  sensitive = true
}

variable "database_name" {
  default   = "pds_nucleus"
  type      = string
  sensitive = true
}

variable "airflow_version" {
  description = "PDS Nucleus Airflow Version"
  default     = "3.3.1"
  type        = string
}

variable "lambda_runtime" {
  description = "Lambda runtime"
  default     = "python3.13"
  type        = string
}

# Mandatory tag variables
variable "tag_tenant" {
  type        = string
  description = "Owner Discipline Node (en, sbn, img, atm etc.)"
  default     = "en"
}

variable "tag_venue" {
  type        = string
  description = "Environment (pds-cds-dev, pds-cds-prod)"
  default     = "pds-cds-dev"
}

variable "tag_component" {
  type        = string
  description = "Component name (dum, nucleus, registry, etc.)"
  default     = "nucleus"
}

variable "tag_cicd" {
  type        = string
  description = "Deployment method (iac, cd, etc.)"
  default     = "iac"
}

variable "tag_managedby" {
  type        = string
  description = "PDS Team Email"
  default     = "pds-operator@jpl.nasa.gov"
}

variable "pds_validate_and_harvest_dag_file_name" {
  description = "PDS Validate and Harvest DAG file name (no archive task)"
  default     = "pds-validate-and-harvest.py"
  type        = string
}

variable "pds_validate_and_harvest_dag_id" {
  description = "PDS Validate and Harvest DAG ID (no archive task)"
  default     = "pds-validate-and-harvest"
  type        = string
}

variable "pds_basic_registry_data_load_dag_file_name" {
  description = "PDS Basic Registry Data Load DAG File Name"
  type        = string
  default     = "pds-basic-registry-load.py"
  sensitive   = true
}

variable "pds_basic_registry_data_load_dag_id" {
  description = "PDS Basic Registry Data Load DAG ID"
  default     = "pds-basic-registry-load"
  type        = string
}

variable "pds_nucleus_s3_backlog_processor_dag_file_name" {
  description = "PDS Nucleus S3 Backlog Processor DAG File Name"
  type        = string
  default     = "pds-nucleus-s3-backlog-processor.py"
  sensitive   = true
}

variable "pds_nucleus_s3_backlog_processor_dag_id" {
  description = "PDS Nucleus S3 Backlog Processor DAG ID"
  default     = "pds-nucleus-s3-backlog-processor"
  type        = string
}

variable "pds_nucleus_default_airflow_dag_id" {
  description = "PDS Nucleus Default DAG ID"
  default     = "pds-validate-and-harvest"
  type        = string
}

variable "alert_email_addresses" {
  description = "Email addresses that get Nucleus alerts (DLQ, file-save queue age, cost). Each must confirm the SNS subscription email."
  type        = list(string)
  default     = []
}

variable "file_save_queue_max_age_seconds" {
  description = "Alert when the oldest message in a file-save queue is older than this. The queue keeps messages 4 days (345600 s)."
  type        = number
  default     = 86400 # 1 day

  validation {
    condition     = var.file_save_queue_max_age_seconds > 0 && var.file_save_queue_max_age_seconds < 345600
    error_message = "file_save_queue_max_age_seconds must be above 0 and below the 4-day queue retention (345600)."
  }
}

variable "monthly_budget_limit_usd" {
  description = "Monthly cost budget in USD for budget_services. Emails at 80% of actual and 100% of forecast cost. 0 turns the budget off."
  type        = number
  default     = 0
}

variable "budget_services" {
  description = "Cost Explorer service names the budget counts. Empty counts the whole account."
  type        = list(string)
  default     = ["Amazon Elastic File System", "Amazon Elastic Container Service"]
}
