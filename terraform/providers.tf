terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.41" # 6.41 adds aws_ecs_task_definition s3files_volume_configuration
    }
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      product = "PDS Nucleus"
    }
  }
}
