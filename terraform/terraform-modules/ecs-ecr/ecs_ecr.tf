# Terraform script to create the use case specific ECS task definitions

resource "aws_ecs_cluster" "pds_nucleus_ecs_cluster" {
  name = var.pds_nucleus_ecs_cluster_name

  setting {
    name  = "containerInsights"
    value = "enabled"
  }

  tags = var.tags
}

# The Policy for Permission Boundary
data "aws_iam_policy" "mcp_operator_policy" {
  name = var.permission_boundary_for_iam_roles
}


# Add account ID to templates
data "aws_caller_identity" "current" {}

data "template_file" "deploy_ecr_images_script_template" {
  template = file("terraform-modules/ecs-ecr/docker/template-deploy-ecr-images.sh")
  vars = {
    aws_region              = var.region
    ecs_registry            = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.region}.amazonaws.com"
    registry_loader_version = var.pds_registry_loader_harvest_version
    validate_version        = var.pds_validate_version
  }
  depends_on = [data.aws_caller_identity.current]
}

resource "local_file" "deploy_ecr_images_script_file" {
  content  = data.template_file.deploy_ecr_images_script_template.rendered
  filename = "terraform-modules/ecs-ecr/docker/deploy-ecr-images.sh"

  depends_on = [data.template_file.deploy_ecr_images_script_template]
}

#------------------------------------
# S3 Files volumes (replaces EFS)
#------------------------------------
#
# See docs/design/remove-efs-use-s3-directly.md for the full story. Short
# version: `s3files_volume_configuration` is backed by a real, separate
# AWS service called "S3 Files" (confirmed via `aws s3files help`: "makes
# S3 buckets accessible as high-performance file systems powered by EFS")
# -- NOT a direct FUSE-style mount of an arbitrary bucket. It wraps an
# *existing* bucket (the `bucket` arg on aws_s3files_file_system below) in
# an EFS-like file system/mount-target/access-point resource model, over
# NFS. Confirmed end-to-end against this account: real read+write access
# to an existing bucket's objects via an ECS task.
#
# This is used as a 1:1 replacement for EFS's old role: one S3 Files file
# system per node, backed by that node's existing *config* bucket (not a
# new bucket), mounted at the same "/mnt/data/" path every task already
# uses. This keeps every entrypoint.sh, the Lambda's path generation, and
# the DAG completely unchanged -- only the storage backing the "pds-data"
# volume changes, from EFS to a real S3-backed file system. (The staging
# bucket is deliberately NOT mounted -- s3-to-efs-copy keeps reading it via
# plain `aws s3 cp`, same as before; mounting it was considered but
# dropped because it already has an S3 notification
# (confirmed live: "s3:ObjectAnnotation:*" -> SQS
# pds-nucleus-files-to-save-in-database-${node}) feeding the
# product-completion-checker pipeline.
#
# KNOWN GAP (deliberately deferred, see user direction): mounting the
# staging bucket directly means Config_Init/Config_S3_to_EFS_Copy are no
# longer needed to make data files visible to Validate/Harvest -- EXCEPT
# funpack's ".fz" decompression step, which this change does NOT
# reproduce. Right now Validate/Harvest will only find the *compressed*
# ".fz" file at its mount path, not a decompressed one, because nothing
# writes a decompressed copy anywhere anymore. This is fine as long as
# every batch's data files are already uncompressed (the current
# assumption), but any batch containing a real ".fz" file will fail
# until decompression is re-added -- most likely as a step that writes
# into the (read-write) config bucket mount rather than back into the
# (read-only) staging bucket mount, to avoid retriggering the
# notification above. Tracked as follow-up, not solved here.
locals {
  pds_nucleus_config_bucket_names = [
    for node in var.pds_node_names :
    "${lower(replace(node, "_", "-"))}-${var.pds_nucleus_config_bucket_name_postfix}"
  ]
  pds_nucleus_staging_bucket_names = [
    for node in var.pds_node_names :
    "${lower(replace(node, "_", "-"))}-${var.pds_nucleus_staging_bucket_name_postfix}"
  ]
}

# Dedicated role the S3 Files *service* assumes to read/write the config
# bucket on behalf of each file system below -- separate from the ECS task
# roles, which authorize via the file system's resource policy instead
# (see aws_s3files_file_system_policy below). Confirmed via trial: the
# correct trust principal is "elasticfilesystem.amazonaws.com" (S3 Files
# is EFS-backed under the hood), not "s3files.amazonaws.com".
data "aws_iam_policy_document" "s3files_access_role_assume_role" {
  statement {
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["elasticfilesystem.amazonaws.com"]
    }
    actions = ["sts:AssumeRole"]
  }
}

data "aws_iam_policy_document" "s3files_access_role_policy" {
  count = length(var.pds_node_names)

  statement {
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:ListBucket",
      "s3:GetBucketLocation",
    ]
    resources = [
      "arn:aws:s3:::${local.pds_nucleus_config_bucket_names[count.index]}",
      "arn:aws:s3:::${local.pds_nucleus_config_bucket_names[count.index]}/*",
    ]
  }
}

resource "aws_iam_role" "s3files_access_role" {
  count = length(var.pds_node_names)

  name                 = "pds-nucleus-s3files-access-role-${var.pds_node_names[count.index]}"
  assume_role_policy   = data.aws_iam_policy_document.s3files_access_role_assume_role.json
  permissions_boundary = data.aws_iam_policy.mcp_operator_policy.arn

  inline_policy {
    name   = "pds-nucleus-s3files-access-policy"
    policy = data.aws_iam_policy_document.s3files_access_role_policy[count.index].json
  }

  tags = var.tags
}

resource "aws_s3files_file_system" "pds_data" {
  count    = length(var.pds_node_names)
  bucket   = "arn:aws:s3:::${local.pds_nucleus_config_bucket_names[count.index]}"
  role_arn = aws_iam_role.s3files_access_role[count.index].arn

  tags = var.tags
}

resource "aws_s3files_mount_target" "pds_data_0" {
  count           = length(var.pds_node_names)
  file_system_id  = aws_s3files_file_system.pds_data[count.index].id
  subnet_id       = var.subnet_ids[0]
  security_groups = [var.nucleus_security_group_id]
}

resource "aws_s3files_mount_target" "pds_data_1" {
  count           = length(var.pds_node_names)
  file_system_id  = aws_s3files_file_system.pds_data[count.index].id
  subnet_id       = var.subnet_ids[1]
  security_groups = [var.nucleus_security_group_id]
}

# Resource policy on the file system itself: grants the ECS task roles
# that actually mount it (both the regular task role used by
# config-init/s3-to-efs-copy/validate, and the harvest-specific task role)
# permission to mount, write, and delete. There's no separate "s3files:*"
# IAM action needed on the task roles' own identity policies -- this
# resource policy is the sole authorization mechanism, confirmed via the
# test task.
data "aws_iam_policy_document" "s3files_file_system_policy" {
  count = length(var.pds_node_names)

  statement {
    effect = "Allow"
    principals {
      type = "AWS"
      identifiers = [
        var.pds_nucleus_ecs_task_role_arns[count.index],
        var.pds_nucleus_harvest_ecs_task_role_arns[count.index],
      ]
    }
    actions = [
      "s3files:ClientMount",
      "s3files:ClientWrite",
      "s3files:ClientRootAccess",
    ]
    resources = [aws_s3files_file_system.pds_data[count.index].arn]
  }
}

resource "aws_s3files_file_system_policy" "pds_data" {
  count          = length(var.pds_node_names)
  file_system_id = aws_s3files_file_system.pds_data[count.index].id
  policy         = data.aws_iam_policy_document.s3files_file_system_policy[count.index].json
}

#------------------------------------
# S3 Files volume for the staging bucket (read-only, mounted directly into
# pds-validate/pds-registry-loader-harvest -- eliminates the need to copy
# data files via Config_S3_to_EFS_Copy first; see the KNOWN GAP note above
# re: ".fz" decompression, not yet reproduced by this change).
#------------------------------------

# KNOWN GAP: scoped to "s3:*" on just this bucket (not account-wide, but
# broader than the minimal read set) because CreateFileSystem on this
# *pre-existing* staging bucket failed with "the provided role does not
# have permission to call s3:HeadObject" even with
# GetObject/HeadObject/ListBucket/GetBucketLocation explicitly granted and
# confirmed allowed by `aws iam simulate-principal-policy` -- i.e. not a
# permissions-boundary or SCP denial, since simulation showed it allowed.
# The identical narrow policy worked fine for the config bucket (freshly
# created by this same Terraform), so something about this specific
# pre-existing bucket requires more than the obvious action set; "s3:*"
# confirmed working via a targeted apply. Not yet root-caused which exact
# action(s) beyond the obvious four are actually required -- narrowing
# this is a follow-up, not solved here.
data "aws_iam_policy_document" "s3files_staging_access_role_policy" {
  count = length(var.pds_node_names)

  statement {
    effect  = "Allow"
    actions = ["s3:*"]
    resources = [
      "arn:aws:s3:::${local.pds_nucleus_staging_bucket_names[count.index]}",
      "arn:aws:s3:::${local.pds_nucleus_staging_bucket_names[count.index]}/*",
    ]
  }
}

resource "aws_iam_role" "s3files_staging_access_role" {
  count = length(var.pds_node_names)

  name                 = "pds-nucleus-s3files-staging-access-role-${var.pds_node_names[count.index]}"
  assume_role_policy   = data.aws_iam_policy_document.s3files_access_role_assume_role.json
  permissions_boundary = data.aws_iam_policy.mcp_operator_policy.arn

  inline_policy {
    name   = "pds-nucleus-s3files-staging-access-policy"
    policy = data.aws_iam_policy_document.s3files_staging_access_role_policy[count.index].json
  }

  tags = var.tags
}

resource "aws_s3files_file_system" "pds_staging" {
  count    = length(var.pds_node_names)
  bucket   = "arn:aws:s3:::${local.pds_nucleus_staging_bucket_names[count.index]}"
  role_arn = aws_iam_role.s3files_staging_access_role[count.index].arn

  tags = var.tags
}

resource "aws_s3files_mount_target" "pds_staging_0" {
  count           = length(var.pds_node_names)
  file_system_id  = aws_s3files_file_system.pds_staging[count.index].id
  subnet_id       = var.subnet_ids[0]
  security_groups = [var.nucleus_security_group_id]
}

resource "aws_s3files_mount_target" "pds_staging_1" {
  count           = length(var.pds_node_names)
  file_system_id  = aws_s3files_file_system.pds_staging[count.index].id
  subnet_id       = var.subnet_ids[1]
  security_groups = [var.nucleus_security_group_id]
}

# Read-only: ClientMount only, no ClientWrite/ClientRootAccess -- only
# pds-validate and pds-registry-loader-harvest mount this (config-init and
# s3-to-efs-copy don't need the staging bucket directly), and neither
# should ever write to it (see the notification note above).
data "aws_iam_policy_document" "s3files_staging_file_system_policy" {
  count = length(var.pds_node_names)

  statement {
    effect = "Allow"
    principals {
      type = "AWS"
      identifiers = [
        var.pds_nucleus_ecs_task_role_arns[count.index],
        var.pds_nucleus_harvest_ecs_task_role_arns[count.index],
      ]
    }
    actions   = ["s3files:ClientMount"]
    resources = [aws_s3files_file_system.pds_staging[count.index].arn]
  }
}

resource "aws_s3files_file_system_policy" "pds_staging" {
  count          = length(var.pds_node_names)
  file_system_id = aws_s3files_file_system.pds_staging[count.index].id
  policy         = data.aws_iam_policy_document.s3files_staging_file_system_policy[count.index].json
}

#------------------------------------
# ECR Repositories
#------------------------------------

resource "aws_ecr_repository" "pds_nucleus_config_init" {
  name                 = "pds-nucleus-config-init"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = var.tags
}

resource "aws_ecr_repository" "pds_nucleus_s3_to_efs_copy" {
  name                 = "pds-nucleus-s3-to-efs-copy"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = var.tags
}

resource "aws_ecr_repository" "pds_registry_loader_harvest" {
  name                 = "pds-registry-loader-harvest"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = var.tags
}

resource "aws_ecr_repository" "pds_validate" {
  name                 = "pds-validate"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = var.tags
}

resource "aws_ecr_repository" "pds_nucleus_tools_java" {
  name                 = "pds-nucleus-tools-java"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = var.tags
}



#-------------------------------------
# PDS Registry Loader Harvest ECS Task
#-------------------------------------

# CloudWatch Log Group for PDS Registry Loader Harvest ECS Task
resource "aws_cloudwatch_log_group" "pds-registry-loader-harvest-log-group" {
  count = length(var.pds_node_names)
  name  = "${var.pds_registry_loader_harvest_cloudwatch_logs_group}-${var.pds_node_names[count.index]}"
  tags  = var.tags
}

# Replace PDS Registry Loader Harvest related variables in pds-registry-loader-harvest-containers.json
data "template_file" "pds-registry-loader-harvest-containers-json-template" {
  count    = length(var.pds_node_names)
  template = file("terraform-modules/ecs-ecr/container-definitions/pds-registry-loader-harvest-containers.json")
  vars = {
    pds_registry_loader_harvest_ecr_image_path         = aws_ecr_repository.pds_registry_loader_harvest.repository_url
    pds_registry_loader_harvest_cloudwatch_logs_group  = "${var.pds_registry_loader_harvest_cloudwatch_logs_group}-${var.pds_node_names[count.index]}"
    pds_registry_loader_harvest_cloudwatch_logs_region = var.pds_registry_loader_harvest_cloudwatch_logs_region
    pds_nucleus_staging_bucket_name                    = local.pds_nucleus_staging_bucket_names[count.index]
  }
}

# PDS Registry Loader Harvest Task Definition
resource "aws_ecs_task_definition" "pds-registry-loader-harvest" {
  count                    = length(var.pds_node_names)
  family                   = "pds-registry-loader-harvest-task-definition-${var.pds_node_names[count.index]}"
  requires_compatibilities = ["EC2", "FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 2048
  memory                   = 4096

  runtime_platform {
    operating_system_family = "LINUX"
  }

  volume {
    name = "pds-data"

    s3files_volume_configuration {
      file_system_arn = aws_s3files_file_system.pds_data[count.index].arn
      root_directory  = "/"
    }
  }

  # Read-only mount of the staging bucket itself -- Validate/Harvest read
  # product data files directly from here now, no Config_S3_to_EFS_Copy
  # step needed. See the KNOWN GAP comment above: ".fz" decompression is
  # not yet reproduced, so this only works for already-uncompressed data.
  volume {
    name = "pds-data-staging"

    s3files_volume_configuration {
      file_system_arn = aws_s3files_file_system.pds_staging[count.index].arn
      root_directory  = "/"
    }
  }

  container_definitions = data.template_file.pds-registry-loader-harvest-containers-json-template[count.index].rendered
  task_role_arn         = var.pds_nucleus_harvest_ecs_task_role_arns[count.index]
  execution_role_arn    = var.pds_nucleus_ecs_task_execution_role_arn

  tags = var.tags

  depends_on = [
    data.template_file.pds-registry-loader-harvest-containers-json-template,
    aws_s3files_mount_target.pds_data_0,
    aws_s3files_mount_target.pds_data_1,
    aws_s3files_file_system_policy.pds_data,
    aws_s3files_mount_target.pds_staging_0,
    aws_s3files_mount_target.pds_staging_1,
    aws_s3files_file_system_policy.pds_staging,
  ]
}


#-------------------------------------
# PDS Validate ECS Task
#-------------------------------------

# CloudWatch Log Group for PDS Validate ECS Task
resource "aws_cloudwatch_log_group" "pds-validate-log-group" {
  count = length(var.pds_node_names)
  name  = "${var.pds_validate_cloudwatch_logs_group}-${var.pds_node_names[count.index]}"
  tags  = var.tags
}

# Replace PDS Validate ECR Image Path in pds-validate-containers.json
data "template_file" "pds-validate-containers-json-template" {
  count    = length(var.pds_node_names)
  template = file("terraform-modules/ecs-ecr/container-definitions/pds-validate-containers.json")
  vars = {
    pds_validate_ecr_image_path         = aws_ecr_repository.pds_validate.repository_url
    pds_validate_cloudwatch_logs_group  = "${var.pds_validate_cloudwatch_logs_group}-${var.pds_node_names[count.index]}"
    pds_validate_cloudwatch_logs_region = var.pds_validate_cloudwatch_logs_region
    pds_nucleus_staging_bucket_name     = local.pds_nucleus_staging_bucket_names[count.index]
  }
}

# PDS Validate ECS Task Definition
resource "aws_ecs_task_definition" "pds-validate-task-definition" {
  count                    = length(var.pds_node_names)
  family                   = "pds-validate-task-definition-${var.pds_node_names[count.index]}"
  requires_compatibilities = ["EC2", "FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 2048
  memory                   = 4096

  runtime_platform {
    operating_system_family = "LINUX"
  }

  volume {
    name = "pds-data"

    s3files_volume_configuration {
      file_system_arn = aws_s3files_file_system.pds_data[count.index].arn
      root_directory  = "/"
    }
  }

  # Read-only mount of the staging bucket itself -- see the matching
  # volume/comment on pds-registry-loader-harvest above.
  volume {
    name = "pds-data-staging"

    s3files_volume_configuration {
      file_system_arn = aws_s3files_file_system.pds_staging[count.index].arn
      root_directory  = "/"
    }
  }

  container_definitions = data.template_file.pds-validate-containers-json-template[count.index].rendered
  task_role_arn         = var.pds_nucleus_ecs_task_role_arns[count.index]
  execution_role_arn    = var.pds_nucleus_ecs_task_execution_role_arn

  tags = var.tags

  depends_on = [
    data.template_file.pds-validate-containers-json-template,
    aws_s3files_mount_target.pds_data_0,
    aws_s3files_mount_target.pds_data_1,
    aws_s3files_file_system_policy.pds_data,
    aws_s3files_mount_target.pds_staging_0,
    aws_s3files_mount_target.pds_staging_1,
    aws_s3files_file_system_policy.pds_staging,
  ]
}


#-------------------------------------
# PDS Validate Ref ECS Task
#-------------------------------------

# CloudWatch Log Group for PDS Validate Ref ECS Task
resource "aws_cloudwatch_log_group" "pds-validate-ref-log-group" {
  count = length(var.pds_node_names)
  name  = "${var.pds_validate_ref_cloudwatch_logs_group}-${var.pds_node_names[count.index]}"
  tags  = var.tags
}

# Replace PDS Validate Ref ECR Image Path in pds-validate-refs-containers.json
data "template_file" "pds-validate-ref-containers-json-template" {
  count = length(var.pds_node_names)

  template = file("terraform-modules/ecs-ecr/container-definitions/pds-validate-refs-containers.json")
  vars = {
    pds_validate_ref_ecr_image_path = aws_ecr_repository.pds_validate.repository_url
    # Validate image is reused
    pds_validate_ref_cloudwatch_logs_group  = "${var.pds_validate_ref_cloudwatch_logs_group}-${var.pds_node_names[count.index]}"
    pds_validate_ref_cloudwatch_logs_region = var.region
  }
}


#---------------------------------------------
# PDS Nucleus Config Init ECS Task Definition
#---------------------------------------------

# CloudWatch Log Group for PDS Nucleus Config Init ECS Task
resource "aws_cloudwatch_log_group" "pds-nucleus-config-init-log-group" {
  count = length(var.pds_node_names)
  name  = "${var.pds_nucleus_config_init_cloudwatch_logs_group}-${var.pds_node_names[count.index]}"
  tags  = var.tags
}

# Replace PDS Nucleus Config Init ECR Image Path in pds-nucleus-config-init-containers.json
data "template_file" "pds-nucleus-config-init-containers-json-template" {
  count = length(var.pds_node_names)

  template = file("terraform-modules/ecs-ecr/container-definitions/pds-nucleus-config-init-containers.json")
  vars = {
    pds_nucleus_config_init_ecr_image_path         = aws_ecr_repository.pds_nucleus_config_init.repository_url
    pds_nucleus_config_init_cloudwatch_logs_group  = "${var.pds_nucleus_config_init_cloudwatch_logs_group}-${var.pds_node_names[count.index]}"
    pds_nucleus_config_init_cloudwatch_logs_region = var.region
  }
}

# PDS Nucleus Config Init Task Definition
resource "aws_ecs_task_definition" "pds-nucleus-config-init-task-definition" {
  count                    = length(var.pds_node_names)
  family                   = "pds-nucleus-config-init-task-definition-${var.pds_node_names[count.index]}"
  requires_compatibilities = ["EC2", "FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 2048
  memory                   = 4096

  runtime_platform {
    operating_system_family = "LINUX"
  }

  volume {
    name = "pds-data"

    s3files_volume_configuration {
      file_system_arn = aws_s3files_file_system.pds_data[count.index].arn
      root_directory  = "/"
    }
  }

  container_definitions = data.template_file.pds-nucleus-config-init-containers-json-template[count.index].rendered
  task_role_arn         = var.pds_nucleus_ecs_task_role_arns[count.index]
  execution_role_arn    = var.pds_nucleus_ecs_task_execution_role_arn

  tags = var.tags

  depends_on = [
    data.template_file.pds-nucleus-config-init-containers-json-template,
    aws_s3files_mount_target.pds_data_0,
    aws_s3files_mount_target.pds_data_1,
    aws_s3files_file_system_policy.pds_data,
  ]
}


#---------------------------------------------
# PDS Nucleus S3 to EFS Copy ECS Task Definition
#---------------------------------------------

# Replace PDS Nucleus S3 to EFS Copy ECR Image Path in pds-nucleus-s3-to-efs-copy-containers.json
data "template_file" "pds-nucleus-s3-to-efs-copy-containers-json-template" {
  count    = length(var.pds_node_names)
  template = file("terraform-modules/ecs-ecr/container-definitions/pds-nucleus-s3-to-efs-copy-containers.json")
  vars = {
    pds_nucleus_s3_to_efs_copy_ecr_image_path         = aws_ecr_repository.pds_nucleus_s3_to_efs_copy.repository_url
    pds_nucleus_s3_to_efs_copy_cloudwatch_logs_group  = "${var.pds_nucleus_s3_to_efs_copy_cloudwatch_logs_group}-${var.pds_node_names[count.index]}"
    pds_nucleus_s3_to_efs_copy_cloudwatch_logs_region = var.region
  }
}

# PDS Nucleus S3 to EFS Copy Task Definition
resource "aws_ecs_task_definition" "pds-nucleus-s3-to-efs-copy-task-definition" {
  count                    = length(var.pds_node_names)
  family                   = "pds-nucleus-s3-to-efs-copy-task-definition-${var.pds_node_names[count.index]}"
  requires_compatibilities = ["EC2", "FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 2048
  memory                   = 4096

  runtime_platform {
    operating_system_family = "LINUX"
  }

  volume {
    name = "pds-data"

    s3files_volume_configuration {
      file_system_arn = aws_s3files_file_system.pds_data[count.index].arn
      root_directory  = "/"
    }
  }

  container_definitions = data.template_file.pds-nucleus-s3-to-efs-copy-containers-json-template[count.index].rendered
  task_role_arn         = var.pds_nucleus_ecs_task_role_arns[count.index]
  execution_role_arn    = var.pds_nucleus_ecs_task_execution_role_arn

  tags = var.tags

  depends_on = [
    data.template_file.pds-nucleus-s3-to-efs-copy-containers-json-template,
    aws_s3files_mount_target.pds_data_0,
    aws_s3files_mount_target.pds_data_1,
    aws_s3files_file_system_policy.pds_data,
  ]
}


#---------------------------------------------
# PDS Nucleus S3 Backlog Processor ECS Task Definition
#---------------------------------------------

# CloudWatch Log Group for PDS Nucleus S3 Backlog Processor ECS Task
resource "aws_cloudwatch_log_group" "pds-nucleus-s3-backlog-processor-log-group" {
  count             = length(var.pds_node_names)
  name              = "${var.pds_nucleus_s3_backlog_processor_cloudwatch_logs_group}-${var.pds_node_names[count.index]}"
  retention_in_days = 30
  tags              = var.tags
}

# Replace PDS Nucleus S3 Backlog Processor Image Path in pds-nucleus-s3-backlog-processor-containers.json
data "template_file" "pds-nucleus-s3-backlog-processor-containers-json-template" {
  count    = length(var.pds_node_names)
  template = file("terraform-modules/ecs-ecr/container-definitions/pds-nucleus-s3-backlog-processor-containers.json")
  vars = {
    pds_nucleus_tools_java_ecr_image_path                   = aws_ecr_repository.pds_nucleus_tools_java.repository_url
    pds_nucleus_s3_backlog_processor_cloudwatch_logs_group  = "${var.pds_nucleus_s3_backlog_processor_cloudwatch_logs_group}-${var.pds_node_names[count.index]}"
    pds_nucleus_s3_backlog_processor_cloudwatch_logs_region = var.region
  }
}

# PDS Nucleus S3 to EFS Copy Task Definition
resource "aws_ecs_task_definition" "pds-nucleus-s3-backlog-processor-task-definition" {
  count                    = length(var.pds_node_names)
  family                   = "pds-nucleus-s3-backlog-processor-task-definition-${var.pds_node_names[count.index]}"
  requires_compatibilities = ["EC2", "FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 2048
  memory                   = 4096

  runtime_platform {
    operating_system_family = "LINUX"
  }

  container_definitions = data.template_file.pds-nucleus-s3-backlog-processor-containers-json-template[count.index].rendered
  task_role_arn         = var.pds_nucleus_ecs_task_role_arns[count.index]
  execution_role_arn    = var.pds_nucleus_ecs_task_execution_role_arn

  tags = var.tags

  depends_on = [data.template_file.pds-nucleus-s3-backlog-processor-containers-json-template]
}




# Detects images missing from ECR (e.g. pruned after a scan finding) so
# null_resource.deploy_ecr_images below rebuilds/re-pushes them even when
# none of its file-hash triggers changed. See check-ecr-images.sh.
data "external" "ecr_image_check" {
  program = ["bash", "${path.module}/docker/check-ecr-images.sh", var.region]

  depends_on = [
    aws_ecr_repository.pds_nucleus_config_init,
    aws_ecr_repository.pds_nucleus_s3_to_efs_copy,
    aws_ecr_repository.pds_registry_loader_harvest,
    aws_ecr_repository.pds_validate,
    aws_ecr_repository.pds_nucleus_tools_java,
  ]
}

# Deploy ECR images
resource "null_resource" "deploy_ecr_images" {
  triggers = {
    s3_to_efs_copy_hash            = filemd5("terraform-modules/ecs-ecr/docker/s3-to-efs-copy/entrypoint.sh")
    s3_to_efs_copy_dockerfile_hash = filemd5("terraform-modules/ecs-ecr/docker/s3-to-efs-copy/Dockerfile")
    config_init_hash               = filemd5("terraform-modules/ecs-ecr/docker/config-init/entrypoint.sh")
    config_init_dockerfile_hash    = filemd5("terraform-modules/ecs-ecr/docker/config-init/Dockerfile")
    deploy_script_hash             = filemd5("terraform-modules/ecs-ecr/docker/template-deploy-ecr-images.sh")

    # Any of these flipping to/from "missing" (or changing digest) means
    # at least one expected image isn't sitting in its repo anymore --
    # rebuild/push everything again, same as a file-hash change would.
    config_init_image_check             = data.external.ecr_image_check.result.pds_nucleus_config_init
    s3_to_efs_copy_image_check          = data.external.ecr_image_check.result.pds_nucleus_s3_to_efs_copy
    registry_loader_harvest_image_check = data.external.ecr_image_check.result.pds_registry_loader_harvest
    validate_image_check                = data.external.ecr_image_check.result.pds_validate
    tools_java_image_check              = data.external.ecr_image_check.result.pds_nucleus_tools_java
  }

  provisioner "local-exec" {
    command = "./terraform-modules/ecs-ecr/docker/deploy-ecr-images.sh"
  }

  depends_on = [local_file.deploy_ecr_images_script_file, data.external.ecr_image_check]
}

output "pds_nucleus_ecs_cluster_name" {
  value = aws_ecs_cluster.pds_nucleus_ecs_cluster.name
}

output "pds_nucleus_ecs_subnets" {
  value = aws_ecs_cluster.pds_nucleus_ecs_cluster
}
