# Terraform script to create a IAM roles to be used in Nucleus


data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

data "aws_iam_policy" "mcp_operator_policy" {
  arn = var.permission_boundary_for_iam_roles_arn
}

################################################################
#
# Assume role policies
#
################################################################

data "aws_iam_policy_document" "assume_role_lambda" {
  statement {
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
    actions = ["sts:AssumeRole"]
  }
}


################################################################
#
# IAM Roles and policies used by cognito-auth terraform module
#
################################################################

data "aws_iam_policy_document" "alb_auth_lambda_execution_role_policy" {

  statement {
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents"
    ]
    resources = [
      "arn:aws:logs:*:${data.aws_caller_identity.current.account_id}:log-group:/aws/lambda/${var.pds_nucleus_auth_alb_function_name}:log-stream:*"
    ]
  }

  # No RDS Data API grant here: the /nucleus/products search route calls
  # get_rds_data_client(iam_role_arn, ...), which assumes the caller's
  # Cognito-group-mapped role (Admin/Op/User/Viewer, see
  # pds_nucleus_airflow_admin_policy etc.) -- not this Lambda's own
  # execution role. The RDS Data API grants belong there instead.
}

resource "aws_iam_role" "pds_nucleus_alb_auth_lambda_execution_role" {
  name = "pds_nucleus_alb_auth_lambda_execution_role"
  inline_policy {
    name   = "alb_auth_lambda_execution_role_policy"
    policy = data.aws_iam_policy_document.alb_auth_lambda_execution_role_policy.json
  }
  assume_role_policy   = data.aws_iam_policy_document.assume_role_lambda.json
  permissions_boundary = data.aws_iam_policy.mcp_operator_policy.arn

  tags = var.tags
}

# Common assume role policy
data "aws_iam_policy_document" "pds_nucleus_airflow_assume_role" {
  statement {
    effect = "Allow"
    actions = [
      "sts:AssumeRole"
    ]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:sts::${data.aws_caller_identity.current.account_id}:assumed-role/${aws_iam_role.pds_nucleus_alb_auth_lambda_execution_role.name}/${var.pds_nucleus_auth_alb_function_name}"]
    }
  }
}


# Airflow Admin Role

data "aws_iam_policy_document" "pds_nucleus_airflow_admin_policy" {
  statement {
    effect = "Allow"
    actions = [
      "airflow:CreateWebLoginToken"
    ]
    resources = [
      "arn:aws:airflow:${var.region}:${data.aws_caller_identity.current.account_id}:role/pds-nucleus-airflow-env/Admin"
    ]
  }

  # For the /nucleus/products search route: this is the role search_products
  # actually assumes (via iam_role_arn, the Cognito-group-mapped role), not
  # the ALB-auth Lambda's own execution role -- that grant alone doesn't
  # cover these RDS Data API calls. ExecuteStatement only (search never
  # batches), and scoped to the SELECT-only secret below, never the master
  # one -- IAM can't restrict what SQL gets sent through RDS Data API, only
  # who can call it, so the actual restriction to read-only has to come from
  # which DB user's credentials this role can fetch.
  statement {
    effect = "Allow"
    actions = [
      "rds-data:ExecuteStatement"
    ]
    resources = [
      "arn:aws:rds:*:${data.aws_caller_identity.current.account_id}:cluster:${var.rds_cluster_id}"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue"
    ]
    resources = [
      "arn:aws:secretsmanager:*:${data.aws_caller_identity.current.account_id}:secret:pds/nucleus/rds-readonly/*"
    ]
  }
}

resource "aws_iam_role" "pds_nucleus_admin_role" {
  name = "pds_nucleus_airflow_admin_role"
  inline_policy {
    name   = "pds_nucleus_airflow_admin_policy"
    policy = data.aws_iam_policy_document.pds_nucleus_airflow_admin_policy.json
  }
  assume_role_policy   = data.aws_iam_policy_document.pds_nucleus_airflow_assume_role.json
  permissions_boundary = data.aws_iam_policy.mcp_operator_policy.arn

  tags = var.tags
}


# Airflow Op Role

data "aws_iam_policy_document" "pds_nucleus_airflow_op_policy" {
  statement {
    effect = "Allow"
    actions = [
      "airflow:CreateWebLoginToken"
    ]
    resources = [
      "arn:aws:airflow:${var.region}:${data.aws_caller_identity.current.account_id}:role/pds-nucleus-airflow-env/Op"
    ]
  }

  # See pds_nucleus_airflow_admin_policy above for why this is here.
  statement {
    effect = "Allow"
    actions = [
      "rds-data:ExecuteStatement"
    ]
    resources = [
      "arn:aws:rds:*:${data.aws_caller_identity.current.account_id}:cluster:${var.rds_cluster_id}"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue"
    ]
    resources = [
      "arn:aws:secretsmanager:*:${data.aws_caller_identity.current.account_id}:secret:pds/nucleus/rds-readonly/*"
    ]
  }
}

resource "aws_iam_role" "pds_nucleus_op_role" {
  name = "pds_nucleus_airflow_op_role"
  inline_policy {
    name   = "pds_nucleus_airflow_op_policy"
    policy = data.aws_iam_policy_document.pds_nucleus_airflow_op_policy.json
  }
  assume_role_policy   = data.aws_iam_policy_document.pds_nucleus_airflow_assume_role.json
  permissions_boundary = data.aws_iam_policy.mcp_operator_policy.arn

  tags = var.tags
}



# Airflow User Role

data "aws_iam_policy_document" "pds_nucleus_airflow_user_policy" {
  statement {
    effect = "Allow"
    actions = [
      "airflow:CreateWebLoginToken"
    ]
    resources = [
      "arn:aws:airflow:${var.region}:${data.aws_caller_identity.current.account_id}:role/pds-nucleus-airflow-env/User"
    ]
  }

  # See pds_nucleus_airflow_admin_policy above for why this is here.
  statement {
    effect = "Allow"
    actions = [
      "rds-data:ExecuteStatement"
    ]
    resources = [
      "arn:aws:rds:*:${data.aws_caller_identity.current.account_id}:cluster:${var.rds_cluster_id}"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue"
    ]
    resources = [
      "arn:aws:secretsmanager:*:${data.aws_caller_identity.current.account_id}:secret:pds/nucleus/rds-readonly/*"
    ]
  }
}

resource "aws_iam_role" "pds_nucleus_user_role" {
  name = "pds_nucleus_airflow_user_role"
  inline_policy {
    name   = "pds_nucleus_airflow_user_policy"
    policy = data.aws_iam_policy_document.pds_nucleus_airflow_user_policy.json
  }
  assume_role_policy   = data.aws_iam_policy_document.pds_nucleus_airflow_assume_role.json
  permissions_boundary = data.aws_iam_policy.mcp_operator_policy.arn

  tags = var.tags
}


# Airflow Viewer Role

data "aws_iam_policy_document" "pds_nucleus_airflow_viewer_policy" {
  statement {
    effect = "Allow"
    actions = [
      "airflow:CreateWebLoginToken"
    ]
    resources = [
      "arn:aws:airflow:${var.region}:${data.aws_caller_identity.current.account_id}:role/pds-nucleus-airflow-env/Viewer"
    ]
  }

  # See pds_nucleus_airflow_admin_policy above for why this is here.
  statement {
    effect = "Allow"
    actions = [
      "rds-data:ExecuteStatement"
    ]
    resources = [
      "arn:aws:rds:*:${data.aws_caller_identity.current.account_id}:cluster:${var.rds_cluster_id}"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue"
    ]
    resources = [
      "arn:aws:secretsmanager:*:${data.aws_caller_identity.current.account_id}:secret:pds/nucleus/rds-readonly/*"
    ]
  }
}

resource "aws_iam_role" "pds_nucleus_viewer_role" {
  name = "pds_nucleus_airflow_viewer_role"

  inline_policy {
    name   = "pds_nucleus_airflow_viewer_policy"
    policy = data.aws_iam_policy_document.pds_nucleus_airflow_viewer_policy.json
  }
  assume_role_policy   = data.aws_iam_policy_document.pds_nucleus_airflow_assume_role.json
  permissions_boundary = data.aws_iam_policy.mcp_operator_policy.arn

  tags = var.tags
}



##########################################################
#
# IAM Roles and policies used by ECS tasks
#
##########################################################

#-------------------------------------
# ECS Task Role
#-------------------------------------

# IAM Policy Document for Inline Policy
data "aws_iam_policy_document" "ecs_task_role_inline_policy" {

  count = length(var.pds_node_names)

  statement {
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:CreateLogGroup",
      "logs:PutLogEvents"
    ]
    resources = [
      "arn:aws:logs:*:${data.aws_caller_identity.current.account_id}:log-group:/pds/ecs/*-${var.pds_node_names[count.index]}:log-stream:ecs/pds-*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "s3:GetBucket*",
      "s3:GetObject*",
      "s3:List*"
    ]
    resources = [
      "arn:aws:s3:::${lower(replace(var.pds_node_names[count.index], "_", "-"))}-staging*",
      "arn:aws:s3:::${lower(replace(var.pds_node_names[count.index], "_", "-"))}-staging*/*",
      "arn:aws:s3:::${lower(replace(var.pds_node_names[count.index], "_", "-"))}-archive*",
      "arn:aws:s3:::${lower(replace(var.pds_node_names[count.index], "_", "-"))}-archive*/*",
      "arn:aws:s3:::${lower(replace(var.pds_node_names[count.index], "_", "-"))}-conf*/*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "s3:ListBucket"
    ]
    resources = [
      "arn:aws:s3:::*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "s3:PutObject",
      "s3:PutObjectTagging"
    ]
    resources = [
      "arn:aws:s3:::${lower(replace(var.pds_node_names[count.index], "_", "-"))}-archive*",
      "arn:aws:s3:::${lower(replace(var.pds_node_names[count.index], "_", "-"))}-archive*/*",
      "arn:aws:s3:::${lower(replace(var.pds_node_names[count.index], "_", "-"))}-conf*/*",
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "sqs:sendmessage"
    ]
    resources = [
      "arn:aws:sqs:${var.region}:${data.aws_caller_identity.current.account_id}:pds-nucleus-*-${var.pds_node_names[count.index]}"
    ]
  }

  source_policy_documents = [data.aws_iam_policy_document.s3files_task_client.json]
}

# S3 Files client access for ECS task roles. Mount/read only: write and root
# access to the pds-data file system come from its file system policy
# (ecs_ecr.tf), so the staging file system stays read-only. Scoped by account
# and region, not file system ARN: the file systems are created after this
# module, in module.ecs_ecr.
data "aws_iam_policy_document" "s3files_task_client" {
  statement {
    sid    = "S3FilesClientMount"
    effect = "Allow"
    actions = [
      "s3files:ClientMount",
      "s3files:GetFileSystem",
    ]
    resources = ["arn:aws:s3files:${var.region}:${data.aws_caller_identity.current.account_id}:file-system/*"]
  }
}

# IAM Policy Document for Assume Role
data "aws_iam_policy_document" "ecs_task_role_assume_role" {
  statement {
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    actions = ["sts:AssumeRole"]

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:ecs:${var.region}:${data.aws_caller_identity.current.account_id}:*"]
    }

    condition {
      test     = "StringLike"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

# Create pds_nucleus_ecs_task_roles per PDS Node
resource "aws_iam_role" "pds_nucleus_ecs_task_role" {
  count = length(var.pds_node_names)

  name = "pds_nucleus_ecs_task_role-${var.pds_node_names[count.index]}"
  inline_policy {
    name   = "pds-nucleus-ecs-task-role-inline-policy"
    policy = data.aws_iam_policy_document.ecs_task_role_inline_policy[count.index].json
  }
  assume_role_policy   = data.aws_iam_policy_document.ecs_task_role_assume_role.json
  permissions_boundary = data.aws_iam_policy.mcp_operator_policy.arn

  tags = var.tags
}


#-------------------------------------
# Harvest ECS Task Role
#-------------------------------------

# IAM Policy Document for Inline Policy
data "aws_iam_policy_document" "harvest_ecs_task_role_inline_policy" {
  count = length(var.pds_node_names)

  statement {
    effect = "Allow"
    actions = [
      "ecr:GetDownloadUrlForLayer",
      "ecr:BatchGetImage",
      "ecr:BatchCheckLayerAvailability"
    ]
    resources = [
      "arn:aws:ecr:*:${data.aws_caller_identity.current.account_id}:repository/pds*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:CreateLogGroup",
      "logs:PutLogEvents"
    ]
    resources = [
      "arn:aws:logs:*:${data.aws_caller_identity.current.account_id}:log-group:/pds/ecs/harvest-${var.pds_node_names[count.index]}:log-stream:ecs/pds-registry-loader-harvest/*"
    ]
  }


  statement {
    effect = "Allow"
    actions = [
      "aoss:APIAccessAll"
    ]
    resources = [
      var.pds_nucleus_opensearch_collection_arns[count.index]
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "aoss:DashboardsAccessAll"
    ]
    resources = [
      "arn:aws:aoss:${var.region}:${data.aws_caller_identity.current.account_id}:dashboards/default"
    ]
  }

  source_policy_documents = [data.aws_iam_policy_document.s3files_task_client.json]
}

# IAM Policy Document for Assume Role
data "aws_iam_policy_document" "harvest_ecs_task_role_assume_role" {
  count = length(var.pds_node_names)

  statement {
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    actions = ["sts:AssumeRole"]

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:ecs:${var.region}:${data.aws_caller_identity.current.account_id}:*"]
    }

    condition {
      test     = "StringLike"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_iam_role" "pds_nucleus_harvest_ecs_task_role" {
  count = length(var.pds_node_names)

  name = "pds_nucleus_harvest_ecs_task_role-${var.pds_node_names[count.index]}"
  inline_policy {
    name   = "pds-nucleus-harvest-ecs-task-role-inline-policy"
    policy = data.aws_iam_policy_document.harvest_ecs_task_role_inline_policy[count.index].json
  }
  assume_role_policy   = data.aws_iam_policy_document.harvest_ecs_task_role_assume_role[count.index].json
  permissions_boundary = data.aws_iam_policy.mcp_operator_policy.arn

  tags = var.tags
}


#-------------------------------------
# ECS Task Execution Role
#-------------------------------------

# IAM Policy Document for Inline Policy
data "aws_iam_policy_document" "ecs_task_execution_role_inline_policy" {
  statement {
    effect = "Allow"
    actions = [
      "ecr:GetDownloadUrlForLayer",
      "ecr:BatchGetImage",
      "ecr:BatchCheckLayerAvailability"
    ]
    # https://docs.aws.amazon.com/AmazonECS/latest/developerguide/task-iam-roles.html#ecr-required-iam-permissions
    resources = [
      "arn:aws:ecr:*:${data.aws_caller_identity.current.account_id}:repository/pds*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "ecr:GetAuthorizationToken"
    ]
    resources = [
      "*" // It is required to set this * to make this work
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:CreateLogGroup"
    ]
    resources = [
      "arn:aws:logs:*:${data.aws_caller_identity.current.account_id}:log-group:*:log-stream:*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "ecs:stopTask"
    ]
    resources = [
      "arn:aws:ecs:*:${data.aws_caller_identity.current.account_id}:task/pds-nucleus-ecs/*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue",
      "kms:Decrypt"
    ]
    resources = [
      "arn:aws:secretsmanager:${var.region}:${data.aws_caller_identity.current.account_id}:secret:pds/nucleus/opensearch/creds/*",
      var.aws_secretmanager_key_arn
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue",
      "kms:Decrypt"
    ]
    resources = [
      "arn:aws:secretsmanager:${var.region}:${data.aws_caller_identity.current.account_id}:secret:pds/nucleus/opensearch/creds/*",
      var.aws_secretmanager_key_arn
    ]
  }
}

resource "aws_iam_role" "pds_nucleus_ecs_task_execution_role" {
  name = "pds_nucleus_ecs_task_execution_role"
  inline_policy {
    name   = "pds-nucleus-ecs-task-execution-role-inline-policy"
    policy = data.aws_iam_policy_document.ecs_task_execution_role_inline_policy.json
  }
  assume_role_policy   = data.aws_iam_policy_document.ecs_task_role_assume_role.json
  permissions_boundary = data.aws_iam_policy.mcp_operator_policy.arn

  tags = var.tags
}


##########################################################
#
# IAM Roles and policies used by MWAA
#
##########################################################

# IAM Policy Document for Assume Role
data "aws_iam_policy_document" "assume_role" {
  statement {
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["airflow-env.amazonaws.com", "airflow.amazonaws.com"]
    }
    actions = ["sts:AssumeRole"]
  }
}

# IAM Policy Document for Inline Policy
data "aws_iam_policy_document" "mwaa_inline_policy" {
  statement {
    effect = "Allow"
    actions = [
      "airflow:PublishMetrics"
    ]
    resources = [
      "arn:aws:airflow:*:${data.aws_caller_identity.current.account_id}:role/*/*",
      "arn:aws:airflow:*:${data.aws_caller_identity.current.account_id}:environment/*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "cloudwatch:PutMetricData"
    ]
    resources = [
      "*" // This is required for MWAA (https://docs.aws.amazon.com/mwaa/latest/userguide/mwaa-create-role.html)
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "ecs:RunTask",
      "ecs:DescribeTasks"
    ]
    resources = [
      "arn:aws:ecs:*:${data.aws_caller_identity.current.account_id}:task-definition/pds*:*",
      "arn:aws:ecs:*:${data.aws_caller_identity.current.account_id}:task/pds*/*"
    ]
  }

  # Without this, EcsRunTaskOperator.on_kill() cannot stop the ECS task it
  # started when Airflow gives up on the task instance (timeout, retry,
  # manual clear, or the worker process itself being killed). The ECS task
  # then keeps running orphaned, and a retry can race it -- e.g. two
  # concurrent Config_Init or Harvest attempts writing to the same EFS
  # batch directory or registry entry.
  statement {
    effect = "Allow"
    actions = [
      "ecs:StopTask"
    ]
    resources = [
      "arn:aws:ecs:*:${data.aws_caller_identity.current.account_id}:task/pds*/*"
    ]
  }

  # For Generate_Summary_Report's write to product_tracking -- same cluster/
  # secret every other Lambda in this pipeline already uses via the RDS
  # Data API; MWAA had no database access at all before this.
  statement {
    effect = "Allow"
    actions = [
      "rds-data:ExecuteStatement",
      "rds-data:BatchExecuteStatement"
    ]
    resources = [
      "arn:aws:rds:*:${data.aws_caller_identity.current.account_id}:cluster:${var.rds_cluster_id}"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue"
    ]
    resources = [
      "arn:aws:secretsmanager:*:${data.aws_caller_identity.current.account_id}:secret:pds/nucleus/rds/*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "kms:Decrypt",
      "kms:DescribeKey",
      "kms:GenerateDataKey*",
      "kms:Encrypt"
    ]
    not_resources = ["arn:aws:kms:*:${data.aws_caller_identity.current.account_id}:key/*"]
    condition {
      test     = "StringLike"
      variable = "kms:ViaService"
      values   = ["sqs.${var.region}.amazonaws.com"]
    }
  }

  statement {
    effect = "Allow"
    actions = [
      "logs:DescribeLogGroups"
    ]
    resources = [
      "*" // This is required for MWAA (https://docs.aws.amazon.com/mwaa/latest/userguide/mwaa-create-role.html)
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "sqs:ChangeMessageVisibility",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
      "sqs:GetQueueUrl",
      "sqs:ReceiveMessage",
      "sqs:SendMessage"
    ]
    resources = [
      "arn:aws:sqs:${var.region}:*:airflow-celery-*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "s3:ListAllMyBuckets"
    ]
    resources = [
      "arn:aws:s3:::${var.mwaa_dag_s3_bucket_name}",
      "arn:aws:s3:::${var.mwaa_dag_s3_bucket_name}/*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "s3:GetBucket*",
      "s3:GetObject*",
      "s3:GetAccountPublicAccessBlock",
      "s3:List*"
    ]
    resources = [
      "arn:aws:s3:::pds-nucleus*",
      "arn:aws:s3:::pds-nucleus*/*"
    ]
  }

  # Per-node config buckets (e.g. pds-img-conf-dev) hold dag-data
  # artifacts (product_list.txt, harvest_manifest.txt, etc.) that DAG
  # tasks read directly via boto3 from within the MWAA execution role.
  # This bucket has no restrictive bucket policy (unlike the data/
  # archive buckets, which only allow the Lambda/ECS task roles).
  statement {
    effect = "Allow"
    actions = [
      "s3:GetBucket*",
      "s3:GetObject*",
      "s3:List*"
    ]
    resources = [
      "arn:aws:s3:::pds-*-conf*",
      "arn:aws:s3:::pds-*-conf*/*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:CreateLogGroup",
      "logs:PutLogEvents",
      "logs:GetLogEvents",
      "logs:GetLogRecord",
      "logs:GetLogGroupFields",
      "logs:GetQueryResults"
    ]
    resources = [
      "arn:aws:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:airflow-${var.airflow_env_name}-*",
      "arn:aws:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:/pds/ecs/*:log-stream:ecs/*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "iam:PassRole"
    ]
    resources = [
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/pds_nucleus_ecs_task_role-*",
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/pds_nucleus_harvest_ecs_task_role-*",
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/pds_nucleus_ecs_task_execution_role",
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/pds-registry-task-execution-role"
    ]
  }

}

resource "aws_iam_role" "pds_nucleus_mwaa_execution_role" {
  name = "pds_nucleus_mwaa_execution_role"
  inline_policy {
    name   = "pds-nucleus-mwaa-execution-role-inline-policy"
    policy = data.aws_iam_policy_document.mwaa_inline_policy.json
  }
  assume_role_policy   = data.aws_iam_policy_document.assume_role.json
  permissions_boundary = data.aws_iam_policy.mcp_operator_policy.arn

  tags = var.tags
}


########################################################################
#
# IAM Roles and policies used by product copy completion checker module
#
########################################################################

data "aws_iam_policy_document" "assume_role_airflow" {
  statement {
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["airflow-env.amazonaws.com", "airflow.amazonaws.com"]
    }
    actions = ["sts:AssumeRole"]
  }
}

data "aws_iam_policy_document" "lambda_inline_policy" {

  count = length(var.pds_node_names)

  statement {
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:CreateLogGroup",
      "logs:PutLogEvents"
    ]
    resources = [
      "arn:aws:logs:*:${data.aws_caller_identity.current.account_id}:log-group:*:log-stream:*",
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "rds-data:ExecuteStatement",
      "rds-data:BatchExecuteStatement"
    ]
    resources = [
      "arn:aws:rds:*:${data.aws_caller_identity.current.account_id}:cluster:${var.rds_cluster_id}"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue"
    ]
    resources = [
      "arn:aws:secretsmanager:*:${data.aws_caller_identity.current.account_id}:secret:pds/nucleus/rds/*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "s3:GetBucket*",
      "s3:GetObject*",
      "s3:List*"
    ]
    resources = [
      "arn:aws:s3:::pds-*-staging*",
      "arn:aws:s3:::pds-*-staging*/*",
      "arn:aws:s3:::pds-*-archive*",
      "arn:aws:s3:::pds-*-archive*/*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "s3:PutObject"
    ]
    resources = [
      "arn:aws:s3:::${lower(replace(var.pds_node_names[count.index], "_", "-"))}-conf*/*",
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "airflow:CreateCliToken"
    ]
    resources = [
      "arn:aws:airflow:*:${data.aws_caller_identity.current.account_id}:environment/pds*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes"
    ]
    resources = [
      "arn:aws:sqs:*:${data.aws_caller_identity.current.account_id}:pds-*"
    ]
  }
}

resource "aws_iam_role" "pds_nucleus_lambda_execution_role" {
  count = length(var.pds_node_names)

  name = "pds_nucleus_lambda_execution_role-${var.pds_node_names[count.index]}"
  inline_policy {
    name   = "pds-nucleus-lambda-execution-inline-policy"
    policy = data.aws_iam_policy_document.lambda_inline_policy[count.index].json
  }
  assume_role_policy   = data.aws_iam_policy_document.assume_role_lambda.json
  permissions_boundary = data.aws_iam_policy.mcp_operator_policy.arn

  tags = var.tags
}


###########################################################
#
# IAM Roles and policies used by S3 Files (ecs-ecr module)
#
###########################################################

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

# elasticfilesystem.amazonaws.com is the documented S3 Files service principal:
# https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-files-prereq-policies.html
# The conditions limit it to S3 Files file systems in this account.
data "aws_iam_policy_document" "s3files_access_role_assume_role" {
  statement {
    sid    = "AllowS3FilesAssumeRole"
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["elasticfilesystem.amazonaws.com"]
    }
    actions = ["sts:AssumeRole"]

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:s3files:${var.region}:${data.aws_caller_identity.current.account_id}:file-system/*"]
    }
  }
}

# EventBridge statements shared by both S3 Files roles. S3 Files creates and
# manages DO-NOT-DELETE-S3-Files* rules to detect bucket changes. Per
# https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-files-prereq-policies.html
data "aws_iam_policy_document" "s3files_eventbridge" {
  statement {
    sid    = "EventBridgeManage"
    effect = "Allow"
    actions = [
      "events:DeleteRule",
      "events:DisableRule",
      "events:EnableRule",
      "events:PutRule",
      "events:PutTargets",
      "events:RemoveTargets",
    ]
    resources = ["arn:aws:events:*:*:rule/DO-NOT-DELETE-S3-Files*"]
    condition {
      test     = "StringEquals"
      variable = "events:ManagedBy"
      values   = ["elasticfilesystem.amazonaws.com"]
    }
  }

  statement {
    sid    = "EventBridgeRead"
    effect = "Allow"
    actions = [
      "events:DescribeRule",
      "events:ListTargetsByRule",
    ]
    resources = ["arn:aws:events:*:*:rule/*"]
  }

  # ListRules and ListRuleNamesByTarget support no resource types, so they
  # only work with Resource = "*".
  statement {
    sid    = "EventBridgeList"
    effect = "Allow"
    actions = [
      "events:ListRuleNamesByTarget",
      "events:ListRules",
    ]
    resources = ["*"]
  }
}

# Read/write: S3 Files syncs writes from the pds-data mount back to the bucket.
# Wildcards (GetObject*, ...) cover the versioned actions S3 Files uses.
data "aws_iam_policy_document" "s3files_access_role_policy" {
  count = length(var.pds_node_names)

  source_policy_documents = [data.aws_iam_policy_document.s3files_eventbridge.json]

  statement {
    sid    = "S3BucketPermissions"
    effect = "Allow"
    actions = [
      "s3:GetBucketLocation",
      "s3:ListBucket",
      "s3:ListBucketMultipartUploads",
      "s3:ListBucketVersions",
    ]
    resources = ["arn:aws:s3:::${local.pds_nucleus_config_bucket_names[count.index]}"]
  }

  statement {
    sid    = "S3ObjectPermissions"
    effect = "Allow"
    actions = [
      "s3:AbortMultipartUpload",
      "s3:DeleteObject*",
      "s3:GetObject*",
      "s3:List*",
      "s3:PutObject*",
    ]
    resources = ["arn:aws:s3:::${local.pds_nucleus_config_bucket_names[count.index]}/*"]
  }
}

# Named pds-nucleus-s3files-* (not pds_nucleus_*). DEVELOPER_IAM_POLICY.md grants
# iam:GetRole/iam:PassRole on this prefix. Renaming would replace the role and the
# S3 Files file systems that reference it.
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

# Read-only: the staging volume is mounted read-only. GetObject* includes
# s3:GetObjectVersion, which HeadObject on a version ID requires. Its absence
# likely caused the earlier s3:HeadObject denial on CreateFileSystem.
data "aws_iam_policy_document" "s3files_staging_access_role_policy" {
  count = length(var.pds_node_names)

  source_policy_documents = [data.aws_iam_policy_document.s3files_eventbridge.json]

  statement {
    sid    = "S3BucketReadPermissions"
    effect = "Allow"
    actions = [
      "s3:GetBucketLocation",
      "s3:ListBucket",
      "s3:ListBucketMultipartUploads",
      "s3:ListBucketVersions",
    ]
    resources = ["arn:aws:s3:::${local.pds_nucleus_staging_bucket_names[count.index]}"]
  }

  statement {
    sid       = "S3ObjectReadPermissions"
    effect    = "Allow"
    actions   = ["s3:GetObject*", "s3:List*"]
    resources = ["arn:aws:s3:::${local.pds_nucleus_staging_bucket_names[count.index]}/*"]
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


###########################################################
#
# Outputs
#
###########################################################

output "pds_nucleus_s3files_access_role_arns" {
  value = aws_iam_role.s3files_access_role.*.arn
}

output "pds_nucleus_s3files_staging_access_role_arns" {
  value = aws_iam_role.s3files_staging_access_role.*.arn
}

output "pds_nucleus_alb_auth_lambda_execution_role_arn" {
  value = aws_iam_role.pds_nucleus_alb_auth_lambda_execution_role.arn
}

output "pds_nucleus_admin_role_arn" {
  value = aws_iam_role.pds_nucleus_admin_role.arn
}

output "pds_nucleus_op_role_arn" {
  value = aws_iam_role.pds_nucleus_op_role.arn
}

output "pds_nucleus_user_role_arn" {
  value = aws_iam_role.pds_nucleus_user_role.arn
}


output "pds_nucleus_viewer_role_arn" {
  value = aws_iam_role.pds_nucleus_viewer_role.arn
}

output "pds_nucleus_ecs_task_role_arns" {
  value = aws_iam_role.pds_nucleus_ecs_task_role.*.arn
}

output "pds_nucleus_harvest_ecs_task_role_arns" {
  value = aws_iam_role.pds_nucleus_harvest_ecs_task_role.*.arn
}

output "pds_nucleus_ecs_task_execution_role_arn" {
  value = aws_iam_role.pds_nucleus_ecs_task_execution_role.arn
}

output "pds_nucleus_mwaa_execution_role_arn" {
  value = aws_iam_role.pds_nucleus_mwaa_execution_role.arn
}

output "pds_nucleus_lambda_execution_role_arns" {
  value = aws_iam_role.pds_nucleus_lambda_execution_role.*.arn
}

