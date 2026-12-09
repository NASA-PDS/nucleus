terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0, >= 6.40.0"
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
