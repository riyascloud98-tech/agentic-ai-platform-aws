#!/usr/bin/env bash
# Delete everything this repo created in AWS (asks for confirmation).
#   ./scripts/destroy.sh                 # extra arguments go to terraform destroy
# Remote state: set TF_STATE_BUCKET (see scripts/tf-init.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TF="$ROOT/infra/terraform"
# shellcheck source=scripts/tf-init.sh
. "$ROOT/scripts/tf-init.sh"
tf_init "$TF" >/dev/null
terraform -chdir="$TF" destroy -input=false -var "image_tag=destroy" "$@"
