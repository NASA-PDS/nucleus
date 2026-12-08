#!/bin/bash
# Terraform `external` data source program.
#
# Checks whether each ECR repo deployed by deploy-ecr-images.sh still has
# its "latest" tag. Images can disappear outside of Terraform (e.g.
# pruned after an image-scan finding) without any of the file hashes in
# null_resource.deploy_ecr_images.triggers changing, which would otherwise
# leave `terraform apply` with no signal that a rebuild/push is needed.
# This data source's result is folded into that resource's triggers so a
# missing image is treated the same as a changed Dockerfile.
#
# Per the `external` data source protocol: stdin (a JSON object, unused
# here) is ignored, and exactly one JSON object of string:string is
# printed to stdout on success. A missing image/repo is an *expected*
# outcome here (reported as "missing"), not a failure; any other AWS CLI
# error (credentials, throttling, etc.) is a real failure and propagates
# as a non-zero exit so it surfaces in `terraform plan`/`apply` instead of
# silently forcing an unwanted rebuild.

set -euo pipefail

REGION="$1"

check_image() {
  local repo="$1"
  local output
  if output=$(aws ecr describe-images --region "$REGION" --repository-name "$repo" --image-ids imageTag=latest --query 'imageDetails[0].imageDigest' --output text 2>&1); then
    echo "$output"
    return 0
  fi

  if echo "$output" | grep -qE "ImageNotFoundException|RepositoryNotFoundException"; then
    echo "missing"
    return 0
  fi

  echo "ERROR checking ECR image for repository $repo: $output" >&2
  return 1
}

config_init_digest=$(check_image pds-nucleus-config-init)
s3_to_efs_copy_digest=$(check_image pds-nucleus-s3-to-efs-copy)
registry_loader_harvest_digest=$(check_image pds-registry-loader-harvest)
validate_digest=$(check_image pds-validate)
tools_java_digest=$(check_image pds-nucleus-tools-java)

cat <<EOF
{
  "pds_nucleus_config_init": "$config_init_digest",
  "pds_nucleus_s3_to_efs_copy": "$s3_to_efs_copy_digest",
  "pds_registry_loader_harvest": "$registry_loader_harvest_digest",
  "pds_validate": "$validate_digest",
  "pds_nucleus_tools_java": "$tools_java_digest"
}
EOF
