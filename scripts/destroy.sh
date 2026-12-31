#!/usr/bin/env bash
# Delete everything this repo created in AWS (asks for confirmation).
set -euo pipefail
TF="$(cd "$(dirname "$0")/.." && pwd)/infra/terraform"
terraform -chdir="$TF" init -input=false >/dev/null
terraform -chdir="$TF" destroy -input=false -var "image_tag=destroy" "$@"
