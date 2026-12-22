# Terraform module to create the common resources for PDS Nucleus

# Configure default tags for all resources
locals {
  default_tags = {
    Tenant    = var.tag_tenant
    Venue     = var.tag_venue
    Component = var.tag_component
    CICD      = var.tag_cicd
    ManagedBy = var.tag_managedby
  }
}

module "security-groups" {
  source = "./terraform-modules/security-groups"

  auth_alb_listener_port = var.auth_alb_listener_port
  vpc_id                 = var.vpc_id
  tags                   = local.default_tags
}

module "common" {
  source = "./terraform-modules/common"

  vpc_id                      = var.vpc_id
  vpc_cidr                    = var.vpc_cidr
  mwaa_dag_s3_bucket_name     = var.mwaa_dag_s3_bucket_name
  nucleus_security_group_id   = module.security-groups.nucleus_security_group_id
  pds_shared_logs_bucket_name = var.pds_shared_logs_bucket_name
  tags                        = local.default_tags
}

module "iam" {
  source = "./terraform-modules/iam"

  permission_boundary_for_iam_roles                = var.permission_boundary_for_iam_roles
  pds_nucleus_auth_alb_function_name               = var.pds_nucleus_auth_alb_function_name
  aws_secretmanager_key_arn                        = var.aws_secretmanager_key_arn
  airflow_env_name                                 = var.airflow_env_name
  rds_cluster_id                                   = var.rds_cluster_id
  permission_boundary_for_iam_roles_arn            = var.permission_boundary_for_iam_roles_arn
  region                                           = var.region
  mwaa_dag_s3_bucket_name                          = var.mwaa_dag_s3_bucket_name
  pds_node_names                                   = var.pds_node_names
  pds_nucleus_opensearch_collection_arns           = var.pds_nucleus_opensearch_collection_arns
  pds_nucleus_opensearch_cognito_identity_pool_ids = var.pds_nucleus_opensearch_cognito_identity_pool_ids
  pds_nucleus_config_bucket_name_postfix           = var.pds_nucleus_config_bucket_name_postfix
  pds_nucleus_staging_bucket_name_postfix          = var.pds_nucleus_staging_bucket_name_postfix
  tags                                             = local.default_tags
}

# S3 Files roles moved from the ecs_ecr module to the iam module.
moved {
  from = module.ecs_ecr.aws_iam_role.s3files_access_role
  to   = module.iam.aws_iam_role.s3files_access_role
}

moved {
  from = module.ecs_ecr.aws_iam_role.s3files_staging_access_role
  to   = module.iam.aws_iam_role.s3files_staging_access_role
}

# The Terraform module to create the PDS Nucleus Baseline System (without any project specific components)
module "mwaa-env" {
  source = "./terraform-modules/mwaa-env"

  vpc_id                              = var.vpc_id
  vpc_cidr                            = var.vpc_cidr
  subnet_ids                          = var.subnet_ids
  nucleus_security_group_id           = module.security-groups.nucleus_security_group_id
  airflow_dags_bucket_arn             = module.common.pds_nucleus_airflow_dags_bucket_arn
  permission_boundary_for_iam_roles   = var.permission_boundary_for_iam_roles
  airflow_env_name                    = var.airflow_env_name
  airflow_version                     = var.airflow_version
  pds_nucleus_mwaa_execution_role_arn = module.iam.pds_nucleus_mwaa_execution_role_arn
  tags                                = local.default_tags

  depends_on = [module.security-groups, module.iam, module.common]
}

# The following modules are specific to PDS Registry and are under development. These modules are currently
# capable of successfully deploying some ECS tasks related with PDS Registry. However, these modules
# can be disabled (comment-out) to keep the PDS Nucleus Baseline System clean and to avoid confusions.

module "ecs_ecr" {
  source = "./terraform-modules/ecs-ecr"

  pds_nucleus_ecs_cluster_name = var.pds_nucleus_ecs_cluster_name

  pds_registry_loader_harvest_cloudwatch_logs_group  = var.pds_registry_loader_harvest_cloudwatch_logs_group
  pds_registry_loader_harvest_cloudwatch_logs_region = var.region
  pds_registry_loader_harvest_version                = var.pds_registry_loader_harvest_version
  pds_registry_loader_harvest_commit                 = data.external.registry_loader_commit.result.sha
  staging_bucket_versioning                          = data.external.staging_bucket_versioning.result
  ecr_image_status                                   = { for repo, digest in data.external.ecr_image_check.result : repo => digest == "missing" ? "missing" : "present" }

  pds_validate_version = var.pds_validate_version

  pds_validate_cloudwatch_logs_group      = var.pds_validate_cloudwatch_logs_group
  pds_validate_cloudwatch_logs_region     = var.region
  pds_validate_ref_cloudwatch_logs_group  = var.pds_validate_ref_cloudwatch_logs_group
  pds_validate_ref_cloudwatch_logs_region = var.region

  pds_nucleus_config_init_cloudwatch_logs_group    = var.pds_nucleus_config_init_cloudwatch_logs_group
  pds_nucleus_config_init_cloudwatch_logs_region   = var.region
  pds_nucleus_s3_to_efs_copy_cloudwatch_logs_group = var.pds_nucleus_s3_to_efs_copy_cloudwatch_logs_group

  pds_nucleus_config_bucket_name_postfix  = var.pds_nucleus_config_bucket_name_postfix
  pds_nucleus_staging_bucket_name_postfix = var.pds_nucleus_staging_bucket_name_postfix

  pds_node_names = var.pds_node_names

  aws_secretmanager_key_arn = var.aws_secretmanager_key_arn

  pds_nucleus_ecs_task_execution_role_arn      = module.iam.pds_nucleus_ecs_task_execution_role_arn
  pds_nucleus_ecs_task_role_arns               = module.iam.pds_nucleus_ecs_task_role_arns
  pds_nucleus_harvest_ecs_task_role_arns       = module.iam.pds_nucleus_harvest_ecs_task_role_arns
  pds_nucleus_s3files_access_role_arns         = module.iam.pds_nucleus_s3files_access_role_arns
  pds_nucleus_s3files_staging_access_role_arns = module.iam.pds_nucleus_s3files_staging_access_role_arns

  subnet_ids = var.subnet_ids

  nucleus_security_group_id = module.security-groups.nucleus_security_group_id
  tags                      = local.default_tags

  depends_on = [module.common, module.iam, module.product-copy-completion-checker]


}

# Resolves pds_registry_loader_harvest_version (branch or tag) to a commit SHA
# at plan time. The harvest image is built from that exact commit and rebuilt
# when it changes, e.g. when the branch moves. Lives in the root module so the
# read is not deferred by module.ecs_ecr's depends_on, which would make the SHA
# unknown and force a rebuild on every plan with other pending changes.
data "external" "registry_loader_commit" {
  program = [
    "bash", "${path.module}/terraform-modules/ecs-ecr/docker/resolve-git-ref.sh",
    "https://github.com/NASA-PDS/registry-loader.git", var.pds_registry_loader_harvest_version,
  ]
}

# Reports which ECR images exist ("missing" or the image digest). A missing
# image (pruned after a scan, or never pushed when deploying from another
# host) triggers a rebuild in module.ecs_ecr. Only presence is used as the
# trigger, not the digest: Terraform reads this before the build pushes new
# images, so digests would change on every apply. Lives in the root module so
# module.ecs_ecr's depends_on doesn't defer the read.
data "external" "ecr_image_check" {
  program = ["bash", "${path.module}/terraform-modules/ecs-ecr/docker/check-ecr-images.sh", var.region]
}

# S3 Versioning status of each node's staging bucket. S3 Files requires
# versioning, and Terraform doesn't manage the staging buckets, so
# module.ecs_ecr fails the plan if one isn't "Enabled". Bucket names aren't
# secret; nonsensitive() lets the error message name the bucket.
data "external" "staging_bucket_versioning" {
  program = concat(
    ["bash", "${path.module}/terraform-modules/ecs-ecr/docker/check-bucket-versioning.sh", var.region],
    nonsensitive([for node in var.pds_node_names : "${lower(replace(node, "_", "-"))}-${var.pds_nucleus_staging_bucket_name_postfix}"]),
  )
}

# Warns on plan when images are missing; the same apply rebuilds them.
check "ecr_images_present" {
  assert {
    condition     = !contains(values(data.external.ecr_image_check.result), "missing")
    error_message = "ECR images missing (${join(", ", [for repo, digest in data.external.ecr_image_check.result : repo if digest == "missing"])}). This apply rebuilds and pushes them; the next apply rebuilds once more because the saved trigger was \"missing\"."
  }
}

module "product-copy-completion-checker" {
  source = "./terraform-modules/product-copy-completion-checker"

  database_port                           = var.database_port
  vpc_id                                  = var.vpc_id
  permission_boundary_for_iam_roles       = var.permission_boundary_for_iam_roles
  nucleus_security_group_id               = module.security-groups.nucleus_security_group_id
  pds_nucleus_staging_bucket_name_postfix = var.pds_nucleus_staging_bucket_name_postfix
  pds_nucleus_config_bucket_name_postfix  = var.pds_nucleus_config_bucket_name_postfix
  subnet_ids                              = var.subnet_ids
  pds_nucleus_default_airflow_dag_id      = var.pds_nucleus_default_airflow_dag_id

  pds_node_names                                 = var.pds_node_names
  pds_data_source_names                          = var.pds_data_source_names
  pds_data_source_node_names                     = var.pds_data_source_node_names
  pds_archive_bucket_names                       = var.pds_archive_bucket_names
  pds_nucleus_opensearch_url                     = var.pds_nucleus_opensearch_url
  pds_nucleus_opensearch_registry_names          = var.pds_nucleus_opensearch_registry_names
  pds_nucleus_opensearch_credential_relative_url = var.pds_nucleus_opensearch_credential_relative_url
  pds_nucleus_harvest_replace_prefix_with_list   = var.pds_nucleus_harvest_replace_prefix_with_list
  pds_nucleus_harvest_replace_prefix_list        = var.pds_nucleus_harvest_replace_prefix_list
  pds_registry_search_url_prefix                 = var.pds_registry_search_url_prefix

  database_availability_zones            = var.database_availability_zones
  airflow_env_name                       = var.airflow_env_name
  region                                 = var.region
  pds_nucleus_lambda_execution_role_arns = module.iam.pds_nucleus_lambda_execution_role_arns
  rds_cluster_id                         = var.rds_cluster_id
  database_name                          = var.database_name
  lambda_runtime                         = var.lambda_runtime
  tags                                   = local.default_tags

  depends_on = [module.security-groups, module.iam]

}

module "test-data" {
  source = "./terraform-modules/test-data"

  pds_nucleus_ecs_cluster_name                         = var.pds_nucleus_ecs_cluster_name
  pds_nucleus_ecs_subnets                              = var.subnet_ids
  pds_nucleus_security_group_id                        = module.security-groups.nucleus_security_group_id
  mwaa_dag_s3_bucket_name                              = var.mwaa_dag_s3_bucket_name
  pds_nucleus_default_airflow_dag_id                   = var.pds_nucleus_default_airflow_dag_id
  pds_nucleus_s3_backlog_processor_dag_id              = var.pds_nucleus_s3_backlog_processor_dag_id
  pds_node_names                                       = var.pds_node_names
  pds_data_source_names                                = var.pds_data_source_names
  pds_data_source_node_names                           = var.pds_data_source_node_names
  pds_nucleus_files_to_save_in_database_sqs_queue_urls = module.product-copy-completion-checker.pds_nucleus_files_to_save_in_database_sqs_queue_urls
  pds_db_cluster_arn                                   = module.product-copy-completion-checker.pds_nucleus_rds_cluster_arn
  pds_db_secret_arn                                    = module.product-copy-completion-checker.pds_nucleus_rds_secret_arn
  pds_registry_search_url_prefix                       = var.pds_registry_search_url_prefix
  region                                               = var.region
  tags                                                 = local.default_tags

  depends_on = [module.common, module.ecs_ecr, module.product-copy-completion-checker]
}


# The Terraform module to implement Cognito authentication for PDS Nucleus
module "cognito-auth" {
  source = "./terraform-modules/cognito-auth"

  vpc_id                                         = var.vpc_id
  depends_on                                     = [module.common, module.iam, module.security-groups, module.product-copy-completion-checker]
  region                                         = var.region
  venue                                          = var.venue
  airflow_env_name                               = var.airflow_env_name
  auth_alb_listener_port                         = var.auth_alb_listener_port
  auth_alb_name                                  = var.auth_alb_name
  auth_alb_dns_name_ssm_param                    = var.auth_alb_dns_name_ssm_param
  auth_alb_subnet_ids                            = var.auth_alb_subnet_ids
  auth_alb_listener_certificate_arn              = var.auth_alb_listener_certificate_arn
  nucleus_cloudfront_origin_hostname             = var.nucleus_cloudfront_origin_hostname
  cognito_user_pool_domain                       = var.cognito_user_pool_domain
  cognito_user_pool_id                           = var.cognito_user_pool_id
  aws_elb_account_id_for_the_region              = var.aws_elb_account_id_for_the_region
  pds_nucleus_auth_alb_function_name             = var.pds_nucleus_auth_alb_function_name
  pds_nucleus_alb_auth_lambda_execution_role_arn = module.iam.pds_nucleus_alb_auth_lambda_execution_role_arn
  pds_nucleus_admin_role_arn                     = module.iam.pds_nucleus_admin_role_arn
  pds_nucleus_op_role_arn                        = module.iam.pds_nucleus_op_role_arn
  pds_nucleus_user_role_arn                      = module.iam.pds_nucleus_user_role_arn
  pds_nucleus_viewer_role_arn                    = module.iam.pds_nucleus_viewer_role_arn
  nucleus_auth_alb_security_group_id             = module.security-groups.nucleus_alb_security_group_id
  pds_shared_logs_bucket_name                    = var.pds_shared_logs_bucket_name
  lambda_runtime                                 = var.lambda_runtime
  # For the /nucleus/products search route: product_tracking lives once per
  # node/data-source database, same naming as db_name_for_data_source() in
  # pds-nucleus-init.py. Deliberately the SELECT-only secret, never the
  # master one -- see iam.tf's Airflow role policies for why.
  pds_db_cluster_arn         = module.product-copy-completion-checker.pds_nucleus_rds_cluster_arn
  pds_db_readonly_secret_arn = module.product-copy-completion-checker.pds_nucleus_rds_readonly_secret_arn
  pds_tracking_database_names = [
    for i in range(length(var.pds_data_source_names)) :
    "pds_nucleus_${lower(var.pds_data_source_node_names[i])}_${lower(var.pds_data_source_names[i])}"
  ]
  tags = local.default_tags
}

# Output the ALB URL for Airflow UI
output "pds_nucleus_airflow_ui_urls" {
  value = nonsensitive(module.cognito-auth.pds_nucleus_airflow_ui_urls)
}

# Email alerts: DLQ not empty, file-save queue backing up, monthly cost.
# No dependencies on other modules, so it can be applied on its own:
#   terraform apply -target=module.alerts
module "alerts" {
  source = "./terraform-modules/alerts"

  pds_data_source_names           = var.pds_data_source_names
  pds_data_source_node_names      = var.pds_data_source_node_names
  alert_email_addresses           = var.alert_email_addresses
  file_save_queue_max_age_seconds = var.file_save_queue_max_age_seconds
  monthly_budget_limit_usd        = var.monthly_budget_limit_usd
  budget_services                 = var.budget_services
  tags                            = local.default_tags
}
