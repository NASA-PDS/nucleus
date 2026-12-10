#!/bin/bash
# Terraform `external` data source program.
#
# Prints the S3 Versioning status of each bucket as one JSON object:
#   {"<bucket>": "Enabled" | "Suspended" | "None", ...}
# S3 Files requires versioning on the bucket it mounts. Any AWS error
# (missing bucket, AccessDenied, expired credentials) fails the plan.
#
# Usage: check-bucket-versioning.sh <region> <bucket> [<bucket> ...]

set -euo pipefail

REGION="$1"
shift

json="{"
sep=""
for bucket in "$@"; do
  if ! status=$(aws s3api get-bucket-versioning --region "$REGION" --bucket "$bucket" --query Status --output text 2>&1); then
    echo "ERROR checking versioning on S3 bucket $bucket: $status" >&2
    exit 1
  fi
  json+="${sep}\"${bucket}\": \"${status}\""
  sep=", "
done
json+="}"

echo "$json"
