#!/usr/bin/env bash
# Sourced by deploy.sh and destroy.sh: terraform init for infra/terraform.
#
# State is local by default. Set TF_STATE_BUCKET (and optionally TF_STATE_KEY,
# TF_STATE_REGION) to use the S3 bucket that infra/bootstrap creates, which is
# what the GitHub Actions deploy uses. The S3 backend block is written to a
# git-ignored *_override.tf file, so the committed code stays backend-free.

tf_init() {
  local tf="$1"
  local override="$tf/remote_state_override.tf"

  if [ -z "${TF_STATE_BUCKET:-}" ]; then
    rm -f "$override"
    terraform -chdir="$tf" init -input=false
    return
  fi

  printf 'terraform {\n  backend "s3" {}\n}\n' >"$override"
  terraform -chdir="$tf" init -input=false \
    -backend-config="bucket=$TF_STATE_BUCKET" \
    -backend-config="key=${TF_STATE_KEY:-supportpilot/demo/terraform.tfstate}" \
    -backend-config="region=${TF_STATE_REGION:-${AWS_REGION:-ap-south-1}}" \
    -backend-config="encrypt=true" \
    -backend-config="use_lockfile=true"
}
