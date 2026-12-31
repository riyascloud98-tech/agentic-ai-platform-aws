# Agentic AI Platform on AWS: SupportPilot

[![CI](https://github.com/riyascloud98-tech/agentic-ai-platform-aws/actions/workflows/ci.yml/badge.svg)](https://github.com/riyascloud98-tech/agentic-ai-platform-aws/actions/workflows/ci.yml)

A complete, runnable reference app for an **AI agent in production**: a customer-support assistant that searches a knowledge base, calls tools, streams its answers, and **asks a person before it does anything risky**.

Clone it and run it on your laptop in two commands, with no API key and no cost. Then deploy the same containers to your own AWS account with one script and Terraform ([deploy guide](docs/deploy-aws.md)).

> **SupportPilot** is a demo for a fictional outdoor-gear shop, *Northwind Outdoor Gear*. Every name, order and article in it is made up.

---

## What it does

| | |
|---|---|
| 💬 **Streaming chat** | Answers stream token by token over Server-Sent Events. |
| 🛠 **Agent with tools** | `search_knowledge`, `lookup_order`, `create_ticket`, `request_refund`. The loop is written out by hand, so every tool call is checked and logged. |
| ✋ **Human in the loop** | The assistant cannot refund anything. It files a request; a support lead approves it in the Inbox; a background worker carries it out and tells the customer. |
| 📚 **Knowledge base (RAG)** | Upload Markdown help articles. A worker splits them into passages and indexes them with PostgreSQL full-text search. |
| 🔌 **Partner API** | A separate API for other systems (a CRM, a shop backend), with hashed API keys. In AWS it sits behind API Gateway. |
| ⏱ **Background jobs** | A Postgres job queue (`FOR UPDATE SKIP LOCKED`) with retries and scheduled jobs. No extra queue service needed. |
| 🏢 **Multi-tenant** | Every row carries a tenant; every query is scoped by it. |
| 🧠 **Pluggable LLM** | `fake` (offline, deterministic), `anthropic` (Claude API) or `bedrock` (Claude on Amazon Bedrock with the ECS task role). |

## Architecture

One backend image runs as three services (`SERVICE_ROLE` = `internal`, `external` or `worker`), next to a React web app.

```mermaid
flowchart LR
    U[Browser] -->|HTTPS| ALB[Public load balancer]
    ALB -->|/ | WEB[Web app<br/>React + nginx :3000]
    ALB -->|/api/*| INT[Internal API<br/>Django :8001]
    P[Partner system] -->|HTTPS + keys| GW[API Gateway<br/>throttling, access logs]
    GW -->|VPC link + Cloud Map| EXT[External API<br/>Django :8000]
    INT & EXT --> DB[(PostgreSQL)]
    INT --> C[(Valkey<br/>rate limits)]
    INT & WK --> S3[(S3<br/>documents)]
    WK[Worker<br/>jobs + schedules] --> DB
    INT & EXT -->|tools loop| LLM{{Claude<br/>API or Bedrock}}
```

| Part | Local (`docker compose`) | AWS ([`infra/terraform`](infra/terraform)) |
|---|---|---|
| Web app | `web` (nginx) | ECS Fargate service |
| Internal API | `api-internal` | ECS service behind the public ALB (`/api/*`) |
| External API | `api-external` | ECS service reached through API Gateway HTTP API + VPC link + Cloud Map (no second load balancer) |
| Worker | `worker` | ECS service, no load balancer |
| Database | `postgres` | RDS PostgreSQL 16 (password managed by RDS) |
| Cache | `valkey` | ElastiCache for Valkey (optional, `enable_cache`) |
| Documents | a Docker volume | S3 (encrypted, private, TLS only) |
| Front door | `edge` nginx on :8080 (ALB) and :8090 (API Gateway) | ALB + API Gateway, optional custom domain with ACM |
| Secrets | `.env` | Secrets Manager, injected by ECS (never in Terraform state) |
| Logs and alerts | `docker compose logs` | CloudWatch Logs, alarms, SNS email |

## Deploy to AWS

```bash
cp infra/terraform/terraform.tfvars.example infra/terraform/terraform.tfvars
./scripts/deploy.sh      # builds, pushes to ECR, applies Terraform, waits for ECS
./scripts/destroy.sh     # removes everything
```

The default **low-cost mode** runs at about **US$2–2.5 a day**. It uses no NAT gateway, Fargate Spot and a single-AZ database. The [deploy guide](docs/deploy-aws.md) covers costs, Bedrock, custom domains and destroying.

## CI/CD

GitHub Actions ([setup guide](docs/ci-cd.md)):
- **CI** runs on every pull request: lint, 26 tests on PostgreSQL, the frontend build, image builds, Terraform validate, a Trivy scan and shellcheck.
- **Deploy** is started by hand. It runs CI again and **waits for an approval**, then deploys with the same `deploy.sh`.
- **Sign-in:** the deploy signs in to AWS with **OIDC** (no AWS keys in GitHub). The deploy role has no admin rights and can only create roles that carry a permissions boundary.

### How a chat turn works

```mermaid
sequenceDiagram
    participant B as Browser
    participant A as Internal API
    participant M as Model (Claude / fake)
    participant T as Tools
    participant L as Support lead
    participant W as Worker
    B->>A: POST /messages "Refund SP-1001, it arrived torn"
    A->>M: history + tools (streamed)
    M-->>A: tool_use request_refund(SP-1001)
    A->>T: validate input, create Approval (pending)
    A->>M: tool_result "pending approval"
    M-->>B: "I've sent it to a support lead…" (SSE)
    L->>A: Approve (Inbox)
    A->>W: job execute_approval
    W->>W: refund order, post notice to the chat
```

## Quick start (local, offline)

You need Docker with Compose v2.

```bash
git clone https://github.com/riyascloud98-tech/agentic-ai-platform-aws.git
cd agentic-ai-platform-aws
cp .env.example .env          # then change DJANGO_SECRET_KEY to a random string
docker compose up --build
```

Open **http://localhost:8080** and sign in as `lead` (support lead) or `agent` (support agent). The password is `DEMO_USER_PASSWORD` from your `.env`.

The first start migrates the database and seeds the demo tenant: 2 users, 4 help articles and 6 orders. `LLM_PROVIDER=fake` is the default, so the assistant runs with **no API key and no cost**. It uses the same tool-calling protocol as the real model, with simple rules instead of a model.

### Try this

1. **Assistant** → "How long do I have to return an item?" (searches the help center)
2. "Where is my order SP-1002?" (looks up the order)
3. "I want a refund for SP-1001, the tent arrived torn" (files a refund request, refunds nothing)
4. **Inbox** → approve the refund as `lead`. The worker refunds the order, and the conversation gets a notice (press ↻).
5. **Knowledge** → upload your own `.md` file, then ask about it.
6. **API keys** → create a key, then call the partner API:

```bash
curl http://localhost:8090/v1/orders/SP-1002 -H "Authorization: Bearer spk_..."
curl http://localhost:8090/v1/ask -H "Authorization: Bearer spk_..." \
     -H "Content-Type: application/json" -d '{"question": "What is your warranty on tents?"}'
```

## Use a real model (Claude)

Set it in `.env` and restart:

```bash
LLM_PROVIDER=anthropic
ANTHROPIC_API_KEY=...         # from the Claude Console
```

If you run the backend outside Docker, you can sign in with the `ant` CLI instead of using a key: `ant auth login   # or set ANTHROPIC_API_KEY, ant CLI: https://platform.claude.com/docs/en/cli-sdks-libraries/cli/quickstart`

On AWS, use `LLM_PROVIDER=bedrock`. The ECS task role signs the requests, so the app holds no key.

What the real provider does ([`backend/apps/assistant/llm/claude.py`](backend/apps/assistant/llm/claude.py)):
- It uses the official `anthropic` Python SDK. The default model is **Claude Opus 5.6** (`claude-opus-5-6`; `global.anthropic.claude-opus-5-6` on Bedrock), with adaptive thinking and `effort` set by `LLM_EFFORT`. That model needs 30-day data retention. Under zero data retention, set `LLM_MODEL=claude-opus-5-5`.
- Every turn is streamed. Tool inputs stream too (`eager_input_streaming`), and every tool input is validated before the tool runs.
- **Refusal fallbacks are on.** On the Claude API, server-side `fallbacks: "default"` handles them; on Bedrock, the SDK's `BetaRefusalFallbackMiddleware` does. A refused turn never runs its tools.
- The system prompt is cached (`cache_control`). History is stored exactly as the API returned it and replayed append-only.

## Project layout

```
backend/                     Django 6 + Django REST framework
  supportpilot/              settings, urls_internal (web API), urls_external (partner API), health
  apps/accounts/             tenants, users, roles, hashed API keys, seed_demo
  apps/assistant/            agent loop, tools, LLM providers (fake / Claude), SSE chat API
  apps/knowledge/            uploads (S3 or local), chunking, full-text search, ingest job
  apps/inbox/                orders, tickets, approvals, business rules (services.py)
  apps/partner/              partner API: /v1/ask, /v1/tickets, /v1/orders/<n>
  apps/jobs/                 Postgres job queue, worker command, scheduled jobs
  docker/entrypoint.sh       one image, three roles
  tests/                     pytest suite (runs against real Postgres)
frontend/                    React 19 + TypeScript + Vite, served by nginx (non-root)
edge/nginx.conf              local stand-in for the ALB and API Gateway
docker-compose.yml           the whole stack
infra/terraform/             AWS: VPC, ECS, RDS, S3, ALB, API Gateway, IAM, alarms
infra/bootstrap/             one-time CI setup: state bucket, GitHub OIDC, deploy role, boundary
scripts/                     deploy.sh / destroy.sh (used locally and by CI)
.github/workflows/           ci.yml, deploy.yml, destroy.yml
docs/                        deploy-aws.md, ci-cd.md
```

## Tests

```bash
docker compose run --rm tests        # 26 tests against a real PostgreSQL
```

The tests cover login and roles, tenant isolation, upload → ingest → search, the full agent loop, the refund approval flow through the worker, partner API key auth (bad, revoked, JWT not accepted), rate limiting, tool-input validation and the fallback replay rules.

## Security notes

- Nothing secret is in the code or the image. Settings come from the environment; in AWS, secrets come from Secrets Manager.
- Partner API keys are stored as SHA-256 hashes and shown once.
- The partner API accepts only API keys; the web API accepts only short-lived JWTs.
- Tool inputs from the model are validated, and order and ticket data is always scoped to the caller's tenant.
- The system prompt tells the model that help articles and tool results are data, not instructions. Risky actions (refunds) need a person anyway.
- Uploads: `.md` / `.txt` only, UTF-8, 1 MB max. Storage keys can't escape the media folder.
- The containers run as non-root users. The web app sends a strict Content-Security-Policy, and replies are rendered as React elements, never as raw HTML.
- `/health/live` never touches the database, so a slow database doesn't make the load balancer kill healthy tasks. Health checks answer whatever the `Host` header is (load balancers probe by IP); every other path still checks `ALLOWED_HOSTS`.
- AWS: each task gets its own IAM role with only what it uses (its S3 prefix, specific Bedrock inference profiles). The trust policies carry confused-deputy conditions. ECR tags are immutable, and egress is limited to HTTPS plus the database. The Terraform passes a Trivy scan, and each accepted finding is annotated in the code with the reason.

## Roadmap

- [x] Stage 1: the app, local stack, tests
- [x] Stage 2: Terraform for AWS (VPC, ECS Fargate, RDS PostgreSQL, optional Valkey, S3, ALB, API Gateway + VPC link, Secrets Manager, CloudWatch alarms), with a low-cost mode and a destroy guide
- [x] Stage 3: CI/CD (GitHub Actions: tests, image build, Terraform checks, approved deploys with OIDC)

## License

[MIT](LICENSE)
