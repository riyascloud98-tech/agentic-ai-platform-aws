# CI/CD with GitHub Actions

Three workflows in [`.github/workflows/`](../.github/workflows):

| Workflow | Runs | What it does | AWS access |
|---|---|---|---|
| **CI** (`ci.yml`) | every pull request and every push to `main` | **Backend:** ruff lint and format, 26 tests on a real PostgreSQL, image build · **Frontend:** TypeScript check, Vite build, `npm audit`, image build · **Infrastructure:** `terraform fmt` and `validate` (both stacks), Trivy IaC scan, shellcheck | none |
| **Deploy to AWS** (`deploy.yml`) | by hand, from `main` | runs CI again, **waits for a reviewer to approve**, then runs `scripts/deploy.sh`: images tagged with the commit → ECR → `terraform apply` → waits for ECS to be stable | OIDC, 2-hour session |
| **Destroy AWS stack** (`destroy.yml`) | by hand, from `main`, after typing `destroy` | same approval, then `scripts/destroy.sh` | OIDC |

```mermaid
flowchart LR
    PR[Pull request] --> CI{CI<br/>backend · frontend · infra}
    CI -->|merge| M[main]
    M -->|Run workflow| D1[CI again]
    D1 --> A{{Approval<br/>environment aws-demo}}
    A -->|OIDC: no stored keys| D2[deploy.sh<br/>build → ECR → terraform apply → ECS stable]
```

Deploys are manual on purpose: the stack costs money while it runs, so you deploy for a demo and [destroy](deploy-aws.md#remove-everything) afterwards. To deploy on every merge, add `push: branches: [main]` to `deploy.yml`. The approval still applies.

## How the pipeline signs in to AWS

There are **no AWS keys in GitHub**:
1. The deploy job asks GitHub for a short-lived OIDC token (`id-token: write`, only in that job).
2. AWS trusts the token only if it comes from **this repository and the `aws-demo` environment**: `repo:<owner>/<repo>:environment:aws-demo`, or with immutable subjects `repo:<owner>@<owner-id>/<repo>@<repo-id>:environment:aws-demo` (a deleted and re-created repo with the same name doesn't match). A fork, another repo, or a job outside the environment gets nothing.
3. The `aws-demo` environment has **required reviewers** and allows only `main`, so every deploy needs a person to approve it.

The deploy role (`infra/bootstrap/deploy_policy.tf`) has no admin policy and no `service:*` actions. It lists the calls Terraform and the scripts make:
- **Resources:** limited to the stack's names (`supportpilot-demo-*`) wherever the service supports it.
- **Region:** a `Deny` blocks every Region but yours.
- **IAM:** the role can create only the three ECS roles, only with the **permissions boundary** attached, and can pass them only to ECS tasks. Whatever a future code change puts in those roles, a container can never do more than the boundary allows (pull its images, write its logs, read its own secrets, use its S3 prefix, call Claude on Bedrock).
- **Itself:** it cannot change its own role or the boundary.
- **Secrets:** it can read only the app's own secrets (the Terraform provider reads them back), nothing else in the account.

## One-time setup

You need the AWS CLI signed in to your AWS account as an administrator for this one step, Terraform ≥ 1.11, and the GitHub CLI.

### 1. Create the bootstrap resources

```bash
cd infra/bootstrap
cp terraform.tfvars.example terraform.tfvars   # set github_repository = "<you>/agentic-ai-platform-aws"
# Newer repos use immutable OIDC subjects (owner and repo IDs in the token). Check yours:
gh api repos/<you>/agentic-ai-platform-aws/actions/oidc/customization/sub --jq .sub_claim_prefix
# If it shows repo:<you>@<id>/agentic-ai-platform-aws@<id>, set github_oidc_sub_prefix to that value.
terraform init
terraform apply
```

It creates the state bucket, the GitHub OIDC provider (set `create_github_oidc_provider = false` if your account already has one), the deploy role and the permissions boundary. Cost: a few cents a month for the state bucket.

Its state stays on your laptop (`infra/bootstrap/terraform.tfstate`, git-ignored). Keep it.

### 2. Set the repository variables

```bash
terraform output -raw gh_commands | bash
```

That sets five **variables** (not secrets; none of them is secret): `AWS_REGION`, `AWS_ROLE_ARN`, `TF_STATE_BUCKET`, `TF_STATE_KEY` and `PERMISSIONS_BOUNDARY_ARN`.

Optional variables for the deploy (unset = the Terraform default):

| Variable | Example | Terraform variable |
|---|---|---|
| `LLM_PROVIDER` | `bedrock` | `llm_provider` (`fake` by default) |
| `LOW_COST` | `false` | `low_cost` |
| `ALERT_EMAIL` | `you@example.com` | `alert_email` |
| `DOMAIN_NAME` / `ROUTE53_ZONE_ID` | `supportpilot.example.com` | custom domain. Also set `route53_zone_id` in the bootstrap tfvars, so the deploy role may write that zone. |

### 3. Create the approval environment

GitHub → **Settings → Environments → New environment** → `aws-demo`:
- **Required reviewers:** add yourself.
- **Deployment branches and tags:** *Selected branches* → `main`.

### 4. Deploy

**Actions → Deploy to AWS → Run workflow** (branch `main`). CI runs first, then GitHub asks the reviewer to approve. The job summary shows the app URL when it's done. A first deploy takes about 20 minutes.

## Local and CI share the same state

With the bucket in place, use it from your laptop too, so local and CI deploys manage the same resources:

```bash
vars=$(terraform -chdir=infra/bootstrap output -json github_variables)
export TF_STATE_BUCKET=$(echo "$vars" | jq -r .TF_STATE_BUCKET)
export TF_STATE_KEY=$(echo "$vars" | jq -r .TF_STATE_KEY)
export AWS_REGION=$(echo "$vars" | jq -r .AWS_REGION)
./scripts/deploy.sh
```

`scripts/tf-init.sh` writes the S3 backend to a git-ignored `remote_state_override.tf` only when `TF_STATE_BUCKET` is set. Without it, state stays local, as in the [deploy guide](deploy-aws.md).

If you deployed locally before setting up CI, move your state to the bucket once: `terraform -chdir=infra/terraform init -migrate-state` with the same backend settings.

## Remove the CI setup

Destroy the stack first (workflow or `./scripts/destroy.sh`). Then empty the state bucket (it is versioned, so delete all object versions) and run `terraform destroy` in `infra/bootstrap`.
