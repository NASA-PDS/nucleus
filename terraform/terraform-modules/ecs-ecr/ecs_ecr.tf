# Terraform script to create the use case specific ECS task definitions

resource "aws_ecs_cluster" "pds_nucleus_ecs_cluster" {
  name = var.pds_nucleus_ecs_cluster_name

  setting {
    name  = "containerInsights"
    value = "enabled"
  }

  tags = var.tags
}

# Add account ID to templates
data "aws_caller_identity" "current" {}

data "template_file" "deploy_ecr_images_script_template" {
  template = file("terraform-modules/ecs-ecr/docker/template-deploy-ecr-images.sh")
  vars = {
    aws_region              = var.region
    ecs_registry            = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.region}.amazonaws.com"
    registry_loader_version = var.pds_registry_loader_harvest_version
    registry_loader_commit  = var.pds_registry_loader_harvest_commit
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
# S3 Files volumes
#------------------------------------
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

resource "aws_s3files_file_system" "pds_data" {
  count    = length(var.pds_node_names)
  bucket   = "arn:aws:s3:::${local.pds_nucleus_config_bucket_names[count.index]}"
  role_arn = var.pds_nucleus_s3files_access_role_arns[count.index]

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
    # Read-only: the Lambda writes the batch config to the config bucket through
    # S3, and validate and harvest only read it. Without ClientWrite, no task can
    # change another batch's files; without ClientRootAccess, root reads as a
    # regular user, which is enough for the default root:root 644 files.
    actions   = ["s3files:ClientMount"]
    resources = [aws_s3files_file_system.pds_data[count.index].arn]
  }
}

resource "aws_s3files_file_system_policy" "pds_data" {
  count          = length(var.pds_node_names)
  file_system_id = aws_s3files_file_system.pds_data[count.index].id
  policy         = data.aws_iam_policy_document.s3files_file_system_policy[count.index].json
}

#------------------------------------
# S3 Files volume for the staging bucket (read-only)
#------------------------------------

resource "aws_s3files_file_system" "pds_staging" {
  count    = length(var.pds_node_names)
  bucket   = "arn:aws:s3:::${local.pds_nucleus_staging_bucket_names[count.index]}"
  role_arn = var.pds_nucleus_s3files_staging_access_role_arns[count.index]

  tags = var.tags

  lifecycle {
    # S3 Files requires versioning on the bucket it mounts. The staging buckets
    # aren't managed here, so check before creating or keeping the file system.
    precondition {
      condition     = lookup(var.staging_bucket_versioning, nonsensitive(local.pds_nucleus_staging_bucket_names[count.index]), "None") == "Enabled"
      error_message = "Staging bucket ${nonsensitive(local.pds_nucleus_staging_bucket_names[count.index])} does not have S3 Versioning enabled. S3 Files requires it: enable versioning on the bucket and run plan again."
    }
  }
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
# Used only by the basic-registry-load DAG's Data_Archive task (ARCHIVE:
# S3-to-S3 copy into the hot archive bucket). It never writes under /mnt/data;
# the pds-data mount is read-only, only for reading the batch's data_file_list.txt.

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




# Deploy ECR images. Rebuilds when a build input changes (the rendered deploy
# script, a Dockerfile or entrypoint, the harvest commit) or when an image is
# missing from ECR (ecr_image_status, presence only).
resource "null_resource" "deploy_ecr_images" {
  triggers = {
    deploy_script_hash             = sha256(data.template_file.deploy_ecr_images_script_template.rendered)
    registry_loader_commit         = var.pds_registry_loader_harvest_commit
    ecr_image_status               = jsonencode(var.ecr_image_status)
    s3_to_efs_copy_hash            = filemd5("terraform-modules/ecs-ecr/docker/s3-to-efs-copy/entrypoint.sh")
    s3_to_efs_copy_dockerfile_hash = filemd5("terraform-modules/ecs-ecr/docker/s3-to-efs-copy/Dockerfile")
    config_init_hash               = filemd5("terraform-modules/ecs-ecr/docker/config-init/entrypoint.sh")
    config_init_dockerfile_hash    = filemd5("terraform-modules/ecs-ecr/docker/config-init/Dockerfile")
  }

  provisioner "local-exec" {
    command = "./terraform-modules/ecs-ecr/docker/deploy-ecr-images.sh"
  }

  # The script pushes to these repositories, so they must exist first.
  depends_on = [
    local_file.deploy_ecr_images_script_file,
    aws_ecr_repository.pds_nucleus_config_init,
    aws_ecr_repository.pds_nucleus_s3_to_efs_copy,
    aws_ecr_repository.pds_registry_loader_harvest,
    aws_ecr_repository.pds_validate,
    aws_ecr_repository.pds_nucleus_tools_java,
  ]
}

output "pds_nucleus_ecs_cluster_name" {
  value = aws_ecs_cluster.pds_nucleus_ecs_cluster.name
}

output "pds_nucleus_ecs_subnets" {
  value = aws_ecs_cluster.pds_nucleus_ecs_cluster
}
