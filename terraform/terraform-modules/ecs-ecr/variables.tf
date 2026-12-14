variable "region" {
  type        = string
  description = "Region"
  default     = "us-west-2"
}

variable "pds_nucleus_ecs_cluster_name" {
  type        = string
  description = "The name of the PDS Nucleus ECS cluster"
  sensitive   = true
}

variable "pds_registry_loader_harvest_cloudwatch_logs_group" {
  type        = string
  description = "PDS Registry Loader Harvest CloudWatch Logs Group"
  default     = "/pds/ecs/harvest"
  sensitive   = true
}

variable "pds_registry_loader_harvest_cloudwatch_logs_region" {
  type        = string
  description = "PDS Registry Loader Harvest CloudWatch Logs Region"
  sensitive   = true
}

variable "pds_validate_cloudwatch_logs_group" {
  type        = string
  description = "PDS Validate CloudWatch Logs Group"
  default     = "/pds/ecs/validate"
  sensitive   = true
}

variable "pds_validate_cloudwatch_logs_region" {
  type        = string
  description = "PDS Validate CloudWatch Logs Region"
  sensitive   = true
}

variable "pds_validate_ref_cloudwatch_logs_region" {
  type        = string
  description = "PDS Validate Ref CloudWatch Logs Region"
  sensitive   = true
}

variable "pds_validate_ref_cloudwatch_logs_group" {
  type        = string
  description = "PDS Validate Ref CloudWatch Logs Group"
  default     = "/pds/ecs/validate-ref"
  sensitive   = true
}

variable "pds_nucleus_config_init_cloudwatch_logs_group" {
  type        = string
  description = "PDS Nucleus Config Init CloudWatch Logs Group"
  default     = "/pds/ecs/pds-nucleus-config-init"
  sensitive   = true
}

variable "pds_nucleus_config_init_cloudwatch_logs_region" {
  type        = string
  description = "PDS Nucleus Config Init CloudWatch Logs Region"
  sensitive   = true
}

variable "pds_nucleus_s3_to_efs_copy_cloudwatch_logs_group" {
  type        = string
  description = "PDS Nucleus S3 to EFS Copy CloudWatch Logs Group"
  default     = "/pds/ecs/pds-nucleus-s3-to-efs-copy"
  sensitive   = true
}

variable "pds_nucleus_s3_backlog_processor_cloudwatch_logs_group" {
  type        = string
  description = "PDS Nucleus S3 Backlog Processor CloudWatch Logs Group"
  default     = "/pds/ecs/pds-nucleus-s3-backlog-processor"
  sensitive   = true
}

variable "pds_node_names" {
  type        = list(string)
  description = "List of PDS Node Names"
}

variable "aws_secretmanager_key_arn" {
  type        = string
  description = "The ARN of aws/secretsmanager key"
  sensitive   = true
}

variable "pds_nucleus_ecs_task_role_arns" {
  type        = list(string)
  description = "List of PDS Nucleus ECS task role ARNs"
}

variable "pds_nucleus_harvest_ecs_task_role_arns" {
  type        = list(string)
  description = "List of PDS Registry Loader Harvest ECS Task Role ARNs"
}

variable "pds_nucleus_s3files_access_role_arns" {
  type        = list(string)
  description = "IAM role ARNs S3 Files assumes to access each node's config bucket"
}

variable "pds_nucleus_s3files_staging_access_role_arns" {
  type        = list(string)
  description = "IAM role ARNs S3 Files assumes to access each node's staging bucket"
}

variable "pds_nucleus_ecs_task_execution_role_arn" {
  type        = string
  description = "PDS Nucleus ECS task execution role ARN"
  sensitive   = true
}

variable "subnet_ids" {
  description = "Subnet IDs for the S3 Files mount targets"
  type        = list(string)
  sensitive   = true
}

variable "nucleus_security_group_id" {
  description = "Security group ID attached to the S3 Files mount targets (NFS, port 2049)"
  type        = string
  sensitive   = true
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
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

variable "pds_registry_loader_harvest_commit" {
  description = "Commit SHA that pds_registry_loader_harvest_version resolves to; the harvest image is built from it and rebuilt when it changes"
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{40}$", var.pds_registry_loader_harvest_commit))
    error_message = "pds_registry_loader_harvest_commit must be a 40-character commit SHA."
  }
}

variable "staging_bucket_versioning" {
  description = "S3 Versioning status (\"Enabled\", \"Suspended\" or \"None\") of each staging bucket, keyed by bucket name"
  type        = map(string)
}

variable "ecr_image_status" {
  description = "Per ECR repository: \"present\" or \"missing\". A change rebuilds and pushes the images."
  type        = map(string)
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

variable "pds_nucleus_config_bucket_name_postfix" {
  type        = string
  description = "Postfix of each node's S3 config bucket name, wrapped as the pds-data S3 Files volume"
  sensitive   = true
}

variable "pds_nucleus_staging_bucket_name_postfix" {
  type        = string
  description = "Postfix of each node's S3 staging bucket name, mounted read-only into pds-validate and pds-registry-loader-harvest"
  sensitive   = true
}