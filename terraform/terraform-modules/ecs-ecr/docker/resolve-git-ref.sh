#!/bin/bash
# Resolve a git ref (branch, tag, or commit SHA) of a remote repository to a
# commit SHA, for a Terraform "external" data source.
# Usage: resolve-git-ref.sh <repo-url> <ref>
# Output: {"sha": "<40-char commit SHA>"}

set -euo pipefail

REPO_URL="$1"
REF="$2"

# Already a full commit SHA: use it as is.
if [[ "$REF" =~ ^[0-9a-f]{40}$ ]]; then
  printf '{"sha": "%s"}\n' "$REF"
  exit 0
fi

if ! refs=$(git ls-remote "$REPO_URL" "refs/heads/$REF" "refs/tags/$REF" "refs/tags/$REF^{}" 2>&1); then
  echo "ERROR: git ls-remote failed for $REPO_URL: $refs" >&2
  exit 1
fi

# Prefer the peeled commit of an annotated tag, then the tag, then the branch.
sha=$(awk -v r="refs/tags/$REF^{}" '$2 == r { print $1 }' <<<"$refs")
[[ -z "$sha" ]] && sha=$(awk -v r="refs/tags/$REF" '$2 == r { print $1 }' <<<"$refs")
[[ -z "$sha" ]] && sha=$(awk -v r="refs/heads/$REF" '$2 == r { print $1 }' <<<"$refs")

if [[ -z "$sha" ]]; then
  echo "ERROR: ref '$REF' not found as a branch or tag in $REPO_URL" >&2
  exit 1
fi

printf '{"sha": "%s"}\n' "$sha"
