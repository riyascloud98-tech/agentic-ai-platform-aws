#!/usr/bin/env bash
# Build the images, push them to ECR tagged with the git commit, then let
# Terraform roll the ECS services to that tag.
#
#   ./scripts/deploy.sh                 # asks before each terraform apply
#   ./scripts/deploy.sh -auto-approve   # extra arguments go to terraform apply
#
# Needs: AWS CLI v2 signed in to your account, Terraform >= 1.11, Docker.
# Remote state: set TF_STATE_BUCKET (see scripts/tf-init.sh). GitHub Actions
# runs this same script (.github/workflows/deploy.yml).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TF="$ROOT/infra/terraform"
# shellcheck source=scripts/tf-init.sh
. "$ROOT/scripts/tf-init.sh"

tfvalue() { echo "$1" | terraform -chdir="$TF" console | tr -d '"\r'; }

# ECR tags are immutable, so every build needs its own tag.
TAG="${IMAGE_TAG:-$(git -C "$ROOT" rev-parse --short=12 HEAD)}"
if [ -z "${IMAGE_TAG:-}" ] && ! git -C "$ROOT" diff --quiet HEAD -- backend frontend; then
  TAG="${TAG}-dirty-$(date +%Y%m%d%H%M%S)"
  echo "Uncommitted changes in backend/ or frontend/: using tag $TAG"
fi

echo "==> 1/4 terraform init"
tf_init "$TF"

echo "==> 2/4 container registries"
terraform -chdir="$TF" apply -input=false -target='aws_ecr_repository.this' -target='aws_ecr_lifecycle_policy.this' "$@"

REGION="$(tfvalue 'var.region')"
BACKEND_REPO="$(tfvalue 'aws_ecr_repository.this["backend"].repository_url')"
FRONTEND_REPO="$(tfvalue 'aws_ecr_repository.this["frontend"].repository_url')"
REGISTRY="${BACKEND_REPO%%/*}"

echo "==> 3/4 build and push images ($TAG)"
aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "$REGISTRY"

push() { # repo, context, extra build args...
  local repo="$1" context="$2"; shift 2
  if aws ecr describe-images --region "$REGION" --repository-name "${repo#*/}" --image-ids imageTag="$TAG" >/dev/null 2>&1; then
    echo "$repo:$TAG already in ECR, skipping build"
    return
  fi
  docker build --platform linux/amd64 "$@" -t "$repo:$TAG" "$context"
  docker push "$repo:$TAG"
}
push "$BACKEND_REPO" "$ROOT/backend" --target base
push "$FRONTEND_REPO" "$ROOT/frontend"

echo "==> 4/4 terraform apply (image_tag=$TAG)"
terraform -chdir="$TF" apply -input=false -var "image_tag=$TAG" "$@"

CLUSTER="$(terraform -chdir="$TF" output -raw ecs_cluster)"
echo "Waiting for the ECS services to become stable (a few minutes on the first deploy)..."
aws ecs wait services-stable --region "$REGION" --cluster "$CLUSTER" --services web api-internal api-external worker

echo
echo "App:          $(terraform -chdir="$TF" output -raw app_url)"
echo "Partner API:  $(terraform -chdir="$TF" output -raw partner_api_url)/v1/..."
echo "Demo login:   lead / agent, password:"
echo "              $(terraform -chdir="$TF" output -raw demo_password_command)"
