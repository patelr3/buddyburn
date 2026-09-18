#!/usr/bin/env bash
# Production has one writer: the serialized GitHub Actions Terraform workflow.
# Usage: ./scripts/deploy-prod.sh [API_DIGEST_REF WEB_DIGEST_REF]
# Omit both arguments to rebuild both images; supply both to roll back a release.
set -euo pipefail

if [[ $# != 0 && $# != 2 ]]; then
  echo "Usage: $0 [burnbuddyacr.azurecr.io/burnbuddy/api@sha256:<digest> burnbuddyacr.azurecr.io/burnbuddy/web@sha256:<digest>]" >&2
  exit 2
fi

args=()
if [[ $# == 2 ]]; then
  if [[ ! "$1" =~ ^burnbuddyacr\.azurecr\.io/burnbuddy/api@sha256:[a-f0-9]{64}$ ||
        ! "$2" =~ ^burnbuddyacr\.azurecr\.io/burnbuddy/web@sha256:[a-f0-9]{64}$ ]]; then
    echo "Rollback requires both complete immutable image references from the approved production repositories." >&2
    exit 2
  fi
  args=(-f "api_image=$1" -f "web_image=$2")
fi

command -v gh >/dev/null || { echo "Install GitHub CLI and authenticate with gh auth login." >&2; exit 1; }
echo "Requesting a main-branch production release; Terraform readiness and quality gates remain mandatory."
gh workflow run deploy-production.yml --ref main "${args[@]}"
