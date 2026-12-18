# Terraform script to modify and copy files related with test data

data "aws_s3_bucket" "pds_nucleus_airflow_dags_bucket" {
  bucket = var.mwaa_dag_s3_bucket_name
}

#-----------------------------------------------
# PDS Nucleus Basic Registry Load Use Case DAG
#-----------------------------------------------

# Replace ECS related variables in PDS Basic Registry Load Use Case DAG file for each data source (ECS task definitions stay per-node)
data "template_file" "pds-basic-registry-load-use-case-dag-template" {
  count    = length(var.pds_data_source_names)
  template = file("terraform-modules/test-data/dags/template-${var.pds_basic_registry_data_load_dag_file_name}")
  vars = {
    pds_node_name                     = var.pds_data_source_node_names[count.index]
    pds_nucleus_ecs_cluster_name      = var.pds_nucleus_ecs_cluster_name
    pds_nucleus_ecs_subnets           = jsonencode(var.pds_nucleus_ecs_subnets)
    pds_nucleus_ecs_security_groups   = jsonencode([var.pds_nucleus_security_group_id])
    pds_nucleus_basic_registry_dag_id = "${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-${var.pds_basic_registry_data_load_dag_id}"
    aws_region                        = var.region
  }
}

# Create a default DAG file for each data source
resource "local_file" "pds-basic-registry-load-use-case-dag-file" {
  count    = length(var.pds_data_source_names)
  content  = data.template_file.pds-basic-registry-load-use-case-dag-template[count.index].rendered
  filename = "terraform-modules/test-data/dags/${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-${var.pds_basic_registry_data_load_dag_file_name}"
}

# Create an S3 object for default DAG file of each data source
resource "aws_s3_object" "pds_basic_registry_data_load_dag_file" {
  count  = length(var.pds_data_source_names)
  bucket = var.mwaa_dag_s3_bucket_name
  key    = "dags/${var.pds_data_source_node_names[count.index]}/${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-${var.pds_basic_registry_data_load_dag_file_name}"
  acl    = "private"
  source = local_file.pds-basic-registry-load-use-case-dag-file[count.index].filename
  # FIX: Use md5() on the template content, not filemd5() on the local resource filename.
  source_hash = md5(data.template_file.pds-basic-registry-load-use-case-dag-template[count.index].rendered)

  tags = var.tags

  depends_on = [
    local_file.pds-basic-registry-load-use-case-dag-file,
  ]
}

#-----------------------------------------------
# PDS Nucleus S3 Backlog Processor DAG
#-----------------------------------------------

# Replace ECS related variables in PDS Nucleus S3 Backlog Processor DAG file for each data source (ECS task definitions stay per-node)
data "template_file" "pds-nucleus-s3-backlog-processor-dag-template" {
  count    = length(var.pds_data_source_names)
  template = file("terraform-modules/test-data/dags/template-${var.pds_nucleus_s3_backlog_processor_dag_file_name}")
  vars = {
    pds_node_name                           = var.pds_data_source_node_names[count.index]
    pds_nucleus_ecs_cluster_name            = var.pds_nucleus_ecs_cluster_name
    pds_nucleus_ecs_subnets                 = jsonencode(var.pds_nucleus_ecs_subnets)
    pds_nucleus_ecs_security_groups         = jsonencode([var.pds_nucleus_security_group_id])
    pds_nucleus_s3_backlog_processor_dag_id = "${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-${var.pds_nucleus_s3_backlog_processor_dag_id}"
    pds_nucleus_sqs_queue_url               = var.pds_nucleus_files_to_save_in_database_sqs_queue_urls[count.index]
  }
}

# Create an S3 Backlog Processor DAG file for each data source
resource "local_file" "pds-nucleus-s3-backlog-processor-dag-file" {
  count    = length(var.pds_data_source_names)
  content  = data.template_file.pds-nucleus-s3-backlog-processor-dag-template[count.index].rendered
  filename = "terraform-modules/test-data/dags/${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-${var.pds_nucleus_s3_backlog_processor_dag_file_name}"
}

# Create an S3 object for S3 Backlog Processor DAG file of each data source
resource "aws_s3_object" "pds_nucleus_s3_backlog_processor_dag_file" {
  count  = length(var.pds_data_source_names)
  bucket = var.mwaa_dag_s3_bucket_name
  key    = "dags/${var.pds_data_source_node_names[count.index]}/${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-${var.pds_nucleus_s3_backlog_processor_dag_file_name}"
  acl    = "private"
  source = local_file.pds-nucleus-s3-backlog-processor-dag-file[count.index].filename
  # FIX: Apply the same fix here to prevent a future failure
  source_hash = md5(data.template_file.pds-nucleus-s3-backlog-processor-dag-template[count.index].rendered)

  tags = var.tags

  depends_on = [
    local_file.pds-nucleus-s3-backlog-processor-dag-file,
  ]
}

#-----------------------------------------------
# PDS Nucleus Backlog Feeder DAG
#-----------------------------------------------

# Triggers the backlog processor DAG one prefix at a time, from a prefix list
# kept in an Airflow Variable, while the validate-and-harvest queue has room.
# One per data source. New DAGs start paused in MWAA, so a feeder does nothing
# until someone creates its Variable and unpauses it.
data "template_file" "pds-nucleus-backlog-feeder-dag-template" {
  count    = length(var.pds_data_source_names)
  template = file("terraform-modules/test-data/dags/template-${var.pds_nucleus_backlog_feeder_dag_file_name}")
  vars = {
    pds_node_name                            = var.pds_data_source_node_names[count.index]
    pds_data_source_name                     = var.pds_data_source_names[count.index]
    pds_nucleus_backlog_feeder_dag_id        = "${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-${var.pds_nucleus_backlog_feeder_dag_id}"
    pds_nucleus_s3_backlog_processor_dag_id  = "${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-${var.pds_nucleus_s3_backlog_processor_dag_id}"
    pds_validate_and_harvest_dag_id          = "${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-pds-validate-and-harvest"
    pds_nucleus_backlog_feeder_variable_name = "pds_nucleus_backlog_feeder_${lower(var.pds_data_source_node_names[count.index])}_${lower(var.pds_data_source_names[count.index])}"
    aws_region                               = var.region
  }
}

# Create a Backlog Feeder DAG file for each data source
resource "local_file" "pds-nucleus-backlog-feeder-dag-file" {
  count    = length(var.pds_data_source_names)
  content  = data.template_file.pds-nucleus-backlog-feeder-dag-template[count.index].rendered
  filename = "terraform-modules/test-data/dags/${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-${var.pds_nucleus_backlog_feeder_dag_file_name}"
}

# Create an S3 object for the Backlog Feeder DAG file of each data source
resource "aws_s3_object" "pds_nucleus_backlog_feeder_dag_file" {
  count       = length(var.pds_data_source_names)
  bucket      = var.mwaa_dag_s3_bucket_name
  key         = "dags/${var.pds_data_source_node_names[count.index]}/${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-${var.pds_nucleus_backlog_feeder_dag_file_name}"
  acl         = "private"
  source      = local_file.pds-nucleus-backlog-feeder-dag-file[count.index].filename
  source_hash = md5(data.template_file.pds-nucleus-backlog-feeder-dag-template[count.index].rendered)

  tags = var.tags

  depends_on = [
    local_file.pds-nucleus-backlog-feeder-dag-file,
  ]
}

#-----------------------------------------------
# PDS Validate and Harvest DAG (no archive)
#-----------------------------------------------

# ECS task definitions referenced inside this DAG stay per-node; only the DAG identity (dag_id/file/S3 key) is per-data-source.
data "template_file" "pds-validate-and-harvest-dag-template" {
  count    = length(var.pds_data_source_names)
  template = file("terraform-modules/test-data/dags/template-${var.pds_validate_and_harvest_dag_file_name}")
  vars = {
    pds_node_name                   = var.pds_data_source_node_names[count.index]
    pds_nucleus_ecs_cluster_name    = var.pds_nucleus_ecs_cluster_name
    pds_nucleus_ecs_subnets         = jsonencode(var.pds_nucleus_ecs_subnets)
    pds_nucleus_ecs_security_groups = jsonencode([var.pds_nucleus_security_group_id])
    pds_validate_and_harvest_dag_id = "${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-pds-validate-and-harvest"
    aws_region                      = var.region
    # For Generate_Summary_Report's write to product_tracking. DB name
    # matches db_name_for_data_source() in pds-nucleus-init.py exactly.
    pds_db_cluster_arn = var.pds_db_cluster_arn
    pds_db_secret_arn  = var.pds_db_secret_arn
    pds_db_name        = "pds_nucleus_${lower(var.pds_data_source_node_names[count.index])}_${lower(var.pds_data_source_names[count.index])}"
    # Default only -- the Lambda passes the authoritative value via
    # dag_run.conf at trigger time; this is the fallback for a manual
    # "Trigger DAG w/ config" run.
    pds_registry_search_url_prefix_default = var.pds_registry_search_url_prefix
  }
}

resource "local_file" "pds-validate-and-harvest-dag-file" {
  count    = length(var.pds_data_source_names)
  content  = data.template_file.pds-validate-and-harvest-dag-template[count.index].rendered
  filename = "terraform-modules/test-data/dags/${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-${var.pds_validate_and_harvest_dag_file_name}"
}

resource "aws_s3_object" "pds_validate_and_harvest_dag_file" {
  count       = length(var.pds_data_source_names)
  bucket      = var.mwaa_dag_s3_bucket_name
  key         = "dags/${var.pds_data_source_node_names[count.index]}/${var.pds_data_source_node_names[count.index]}_${var.pds_data_source_names[count.index]}-${var.pds_validate_and_harvest_dag_file_name}"
  acl         = "private"
  source      = local_file.pds-validate-and-harvest-dag-file[count.index].filename
  source_hash = md5(data.template_file.pds-validate-and-harvest-dag-template[count.index].rendered)

  tags = var.tags

  depends_on = [
    local_file.pds-validate-and-harvest-dag-file,
  ]
}
