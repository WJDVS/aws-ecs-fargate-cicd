# aws-ecs-fargate-cicd

**Git push deploys automatically to auto-scaling AWS ECS Fargate containers.**

This project takes a two-tier web app (a React frontend served by nginx and a Node.js API backend that returns a GUID) from "runs on my laptop" to "runs on AWS ECS Fargate, deploys itself on every git push through Jenkins, and scales automatically on CPU load."

When the frontend reaches the backend, the page shows **SUCCESS** plus a GUID. That same check proves every phase works, from my laptop to the cloud.

## At a glance

| What | Result | Where |
|---|---|---|
| Push to live | `git push` → built, scanned and live on ECS Fargate in about 3½ minutes, with no manual steps | Phase 5 |
| Docs-only push | build and deploy skipped, live app verified in about 13 seconds | Phase 8 |
| Security gate | every image scanned in ECR; a CRITICAL or HIGH finding blocks the deploy (it caught a stale `busybox` package) | Phases 5, 7 |
| Auto Scaling | 1.6 million requests in 12 minutes, **0 failed**; backend scaled 1 → 3 tasks and back to 1 | Phase 7 |
| Failure drill | a deliberately broken release was rolled back automatically by the ECS circuit breaker | Phase 6 |
| Which version is live | the API and the page show the commit SHA; the pipeline fails if it doesn't match | Phase 6 |
| Cost | everything is destroyed after each session and rebuilt with one command (`scripts/bootstrap.sh`); idle cost ≈ $2.40/month (the stopped Jenkins disk) | Phases 3, 4, 8 |
| Credentials | no access keys anywhere: IAM roles for Jenkins and ECS, a least-privilege Jenkins policy, HMAC-signed webhooks; full-history security audit before going public | Phases 4, 8 |
| Keyless second pipeline | GitHub Actions deploys from the `gitops` branch through OIDC (one-hour credentials, no stored keys); a token from any other branch is refused | Phase 9 |

**Stack:** AWS (ECS Fargate, ECR, ALB, VPC, IAM, CloudWatch, Application Auto Scaling, S3) · Terraform · Docker · Jenkins · Node.js + Express · React + Vite + nginx · siege · GitHub + GitHub Actions (OIDC)

## Architecture

> Everything in this diagram has been built, deployed and tested; each phase section below shows the evidence.

![Architecture](docs/architecture/architecture-diagram.png)

- **App:** React frontend (nginx, port 80) and Node.js API (port 8080) running as ECS Fargate services behind one Application Load Balancer (`/` → frontend, `/api/*` → backend).
- **Infrastructure as Code:** Terraform builds the VPC, load balancer, ECS cluster and services, ECR repositories, IAM roles, CloudWatch logs and Auto Scaling.
- **CI/CD:** Jenkins on EC2 builds Docker images on every push, tags them with the Git commit SHA, pushes them to ECR and deploys them to ECS.
- **Scaling:** each service scales from 1 to 4 tasks when average CPU passes 50%.

## Phases

Each phase builds on the one before it. Every phase section lists what was built, how it was verified (screenshots and logs) and the problems solved along the way.

| Phase | Title | Status |
|---|---|---|
| 1 | Local Setup & Application Validation | ✅ Complete |
| 2 | Containerization & Local Testing | ✅ Complete |
| 3 | Infrastructure Provisioning (Terraform) | ✅ Complete |
| 4 | Jenkins Master Setup | ✅ Complete |
| 5 | Create & Push Jenkinsfile | ✅ Complete |
| 6 | Deploy & Validate | ✅ Complete |
| 7 | Load Test & Scaling Validation | ✅ Complete |
| 8 | Documentation & Submission | ✅ Complete |
| 9 | Bonus: GitOps with GitHub Actions | ✅ Complete |

## Repository structure

```text
aws-ecs-fargate-cicd/
├── backend/              # Node.js + Express API (port 8080) + Dockerfile
├── frontend/             # React + Vite app, multi-stage Dockerfile, nginx config
├── terraform/            # Terraform: S3 state backend, VPC, security groups, ECR, IAM, ALB, CloudWatch Logs, ECS, Auto Scaling, GitHub OIDC (Phase 9)
├── jenkins/              # Jenkins server: IAM trust/permissions policies (Phase 4), Jenkinsfile (Phase 5)
├── loadtest/             # siege load-test script, run-siege.sh (Phase 7)
├── scripts/              # bootstrap.sh: rebuilds the stack at the start of a session (Phase 8)
├── .github/workflows/    # GitHub Actions pipeline for the gitops branch (Phase 9)
├── docs/
│   ├── architecture/     # architecture diagram: SVG source + rendered PNG (Phase 8)
│   ├── runbooks/         # tested operational procedures (rollback)
│   └── screenshots/      # evidence for each phase
├── docker-compose.yml    # runs both containers locally, routing like the ALB
├── .gitignore            # keeps secrets, state files and build output out of Git
├── .gitattributes        # enforces LF line endings on every machine
└── README.md
```

---

## Phase 1 – Local Setup & Application Validation

**Goal:** run the two-tier app locally and confirm the frontend reaches the backend, before any containers or cloud resources are involved.

### Prerequisites (WSL2 Ubuntu 26.04 on Windows 11)

| Tool | Version | Used in |
|---|---|---|
| Git | 2.x | All phases |
| Node.js (via nvm 0.41.0) | 24 LTS | Phase 1 onward |
| jq | 1.x | API testing |
| Docker / Compose | 29.x / v5.x | Phase 2 onward |
| Terraform | 1.16+ | Phase 3 onward |
| AWS CLI | v2 (IAM user, us-east-1; never root) | Phase 3 onward |

### Application

**Backend** (`backend/`): Node.js 24 + Express 5.3, listening on port 8080.

| Route | Response | Used by |
|---|---|---|
| `GET /api/guid` | `{"message":"SUCCESS","guid":"<uuid>"}` | The React page |
| `GET /api/health` | `{"status":"ok"}` | ALB health check |

- All routes live under `/api` because the ALB forwards `/api/*` without stripping the prefix. The same paths therefore work locally, in Docker and on AWS.
- Each request is logged as one JSON line, ready for CloudWatch Logs.
- The server shuts down gracefully on SIGTERM, so ECS deployments and scale-in don't cut off requests.

**Frontend** (`frontend/`): React 19 + Vite 8, dev server on port 3000. The backend base URL is set in one place, `frontend/src/config.js`.

### Run locally

The backend is tested on its own first, then the frontend is connected to it. If something breaks, this order shows which half is at fault.

#### 1. Clone the repository

```bash
git clone git@github.com:WJDVS/aws-ecs-fargate-cicd.git
cd aws-ecs-fargate-cicd
```

#### 2. Start the backend and test the API

```bash
# Terminal 1 – backend
cd backend && npm install && npm start      # prints: Backend listening on port 8080
```

```bash
# Terminal 2 – test every route (from the repository root)
curl -s http://localhost:8080/api/guid | jq                  # SUCCESS + a new GUID each call
curl -s http://localhost:8080/api/health | jq                # {"status":"ok"}
curl -s http://localhost:8080/does-not-exist | jq            # JSON 404
```

Each request also appears in Terminal 1 as one JSON log line with its path, status code and response time.

![Phase 1 – API tested with curl](docs/screenshots/phase-01-local-setup/phase-01-step-6-curl-api.png)

#### 3. Start the frontend

```bash
# Terminal 2 – frontend (leave the backend running in Terminal 1)
cd frontend && npm install && npm run dev   # http://localhost:3000
```

Expected: the page at `http://localhost:3000` shows **SUCCESS** and a GUID. Each click on **Get a new GUID** returns a new one.

![Phase 1 – SUCCESS + GUID](docs/screenshots/phase-01-local-setup/phase-01-step-8-success-guid.png)

> **Since Phase 2:** the frontend calls the API with a relative URL (`/api/guid`), and the Vite dev server forwards `/api` to `localhost:8080`. These local-development commands work unchanged.

> **Since Phase 3:** the unused CORS middleware was removed and the `X-Powered-By` header disabled, because every environment now calls the API on the same origin. The Phase 1 screenshots show the earlier behaviour.

### Problems I solved

| Symptom | Cause | Fix |
|---|---|---|
| `npm` worked in WSL but `node` was "not found" | WSL adds Windows folders to the Linux `PATH`, so the Windows copy of npm was answering | Installed Node 24 inside Linux with nvm, which puts its own `bin` folder first in `PATH` |
| Blank page, then "Could not reach the backend – Failed to fetch" | The export line in `config.js` was lost while pasting; then the backend process had stopped | Restored the export; tested each link separately (`ss -ltnp`, opening the API URL directly) and restarted the backend in its own terminal |
| Git warned "CRLF will be replaced by LF" | VS Code on Windows saved files with Windows line endings, which break scripts inside Linux containers | Converted files with `dos2unix`, set VS Code to save LF, and added `.gitattributes` so every machine uses LF |

---

## Phase 2 – Containerization & Local Testing

**Goal:** package both apps as Docker images (the exact form ECS Fargate runs) and prove they work together locally, with routing that mirrors the AWS load balancer.

### Images

| Image | Base | Port | Highlights |
|---|---|---|---|
| `ecs-fargate-cicd-backend` | `node:24.22.3-alpine` | 8080 | `npm ci --omit=dev` from the lock file, cache-friendly layer order, runs as non-root `node` user, exec-form `CMD` so SIGTERM reaches Node |
| `ecs-fargate-cicd-frontend` | `node:24.22.3-alpine` → `nginx:1.30.9-alpine` | 80 | Multi-stage build (only `dist/` is shipped), SPA fallback, immutable caching for hashed assets, `no-cache` for `index.html` |

Base images are pinned to exact versions so every build (laptop, Jenkins, GitHub Actions) starts from the same foundation. (Phase 2 used `nginx:1.30.6-alpine`; Phase 3 moved to `1.30.7` after ECR scanning found CVEs, and Phase 8 to `1.30.9` for the same reason. The size measurements below were taken in Phase 2.)

The multi-stage build cut the frontend image from **344 MB** (build stage: Node, source and `node_modules`) to **93 MB** (nginx and static files only), about **73% smaller**. Smaller images push to ECR faster and start faster on Fargate when Auto Scaling adds tasks.

![Phase 2 – image sizes](docs/screenshots/phase-02-docker/phase-02-step-4-image-sizes.png)

Backend container tested on its own: API and health check respond, the app runs as the non-root `node` user, and `docker stop` triggers graceful shutdown (`SIGTERM received, shutting down`), the same signal ECS sends when replacing a task.

![Phase 2 – backend container: curl, non-root user, graceful shutdown](docs/screenshots/phase-02-docker/phase-02-step-3-backend-container-curl.png)

### Routing: one image for every environment

The frontend calls the API with a **relative URL** (`/api/guid`), so the same image works everywhere:

| Environment | Who sends `/api/*` to the backend |
|---|---|
| `npm run dev` | Vite dev proxy → `localhost:8080` |
| `docker compose` | nginx, via the compose-mounted `frontend/nginx-local-api.conf` |
| AWS (Phase 3) | Application Load Balancer path rule → backend target group |

The `/api` proxy is **deliberately not baked into the image**. In ECS the ALB routes `/api`, and a hard-coded `proxy_pass http://backend:8080` would stop nginx from starting there ("host not found in upstream"). If an `/api` request ever reaches the frontend image directly, nginx returns a clear JSON 404, so a routing mistake is obvious.

### Run with Docker Compose

```bash
docker compose up --build -d     # build both images and start them
docker compose ps                # both containers should show (healthy)
# open http://localhost:3000     -> SUCCESS + GUID
docker compose logs -f backend   # JSON request logs
docker compose down              # stop and remove containers
```

- The backend is **not published** to the host (`expose`, not `ports`). Only nginx can reach it, mirroring the AWS security group that allows only the ALB.
- nginx starts only after the backend's `/api/health` check passes (`depends_on: service_healthy`).

![Phase 2 – compose ps healthy](docs/screenshots/phase-02-docker/phase-02-step-7-compose-ps.png)

Expected: the page at `http://localhost:3000` shows **SUCCESS** and a GUID, now served entirely by containers.

![Phase 2 – SUCCESS + GUID from containers](docs/screenshots/phase-02-docker/phase-02-step-7-success-guid.png)

The API is reached through nginx on port 3000, never directly on 8080:

![Phase 2 – API reached through nginx](docs/screenshots/phase-02-docker/phase-02-step-7-api-through-nginx.png)

Browser DevTools confirm the page calls `http://localhost:3000/api/guid` (same origin, no CORS). The response headers `Server: nginx` and `X-Powered-By: Express` show the request passed through nginx and was answered by the backend. (In Phase 3 the backend stopped sending `X-Powered-By` as a hardening step.)

![Phase 2 – same-origin API call in DevTools](docs/screenshots/phase-02-docker/phase-02-step-7-devtools-same-origin.png)

### Problems I solved

| Symptom | Cause | Fix |
|---|---|---|
| `docker build` failed: `open Dockerfile: no such file or directory` | The frontend Dockerfile and `nginx.conf` were created with a relative path (`code frontend/Dockerfile`) while inside `backend/`, so they landed in `backend/frontend/` | Found them with `find`, moved them with absolute paths (`mv`), removed the stray folder with `rmdir`, and now create files from the repo root |

---

## Phase 3 – Infrastructure Provisioning (Terraform)

**Goal:** build the AWS environment entirely from code, then run the Phase 2 images on ECS Fargate behind an Application Load Balancer.

Phase 3 is split into two parts:
- **Part A – Foundations (complete):** state backend, network, firewalls, image repositories and IAM. Nothing in Part A is billed by the hour.
- **Part B – Run the app (complete):** load balancer, logs, ECS cluster and services, Auto Scaling. Billed by the hour, so the whole stack (Part A and Part B) is destroyed after each session.

### Part A – Foundations

#### Pre-flight: backend hardening

Before any image reached AWS, the backend was hardened:
- removed the `cors` dependency and middleware, which no longer did anything because every environment calls the API on the same origin;
- disabled the `X-Powered-By: Express` header, so responses no longer advertise the framework.

Verified through Docker Compose: both containers healthy, SUCCESS + GUID, and neither header present.

#### Terraform state

Terraform's state (its record of everything it has built) is stored remotely in an S3 bucket, `ecs-fargate-cicd-tfstate-<account-id>`:

- created **once with the AWS CLI, outside the Terraform stack**, so `terraform destroy` can never delete it;
- **versioned** (any earlier state can be restored), **encrypted** (AES-256) and **blocked from public access**;
- tagged `Project`, `Environment`, `Owner` and `ManagedBy=manual`;
- locked during every run with Terraform's **native S3 lock file** (`use_lockfile = true`, Terraform ≥ 1.10, no DynamoDB table needed).

The bucket name contains the AWS account ID, so it is not committed. It lives in a git-ignored `terraform/backend.hcl`, and `terraform/backend.hcl.example` shows the format:

```bash
cd terraform
cp backend.hcl.example backend.hcl        # put your account ID in it
terraform init -backend-config=backend.hcl
```

![Phase 3 – terraform init with the S3 backend](docs/screenshots/phase-03-terraform/phase-03-step-1-terraform-init.png)

#### Terraform files (Part A)

| File | Defines | Why |
|---|---|---|
| `providers.tf` | Terraform ≥ 1.10, AWS provider `~> 6.53` (locked at 6.74.0 in `.terraform.lock.hcl`), S3 backend with locking, default tags | Remote, versioned, locked state; every resource tagged `Project` / `Environment` / `Owner` / `ManagedBy` automatically |
| `variables.tf` / `terraform.tfvars` | Inputs and their values (region, names, CIDR ranges, subnets) | One place for settings; no secrets committed |
| `vpc.tf` | VPC `10.0.0.0/16`, public subnets in us-east-1a and us-east-1b, Internet Gateway, route table | Two Availability Zones (required by the ALB); **no NAT Gateway**, to avoid an hourly charge |
| `security-groups.tf` | `alb-sg` (HTTP from the internet; out only to the tasks), `tasks-sg` (80/8080 **only from the ALB**; out only on 443) | The load balancer is the only way in; least-privilege rules in both directions |
| `ecr.tf` | `ecs-fargate-cicd-frontend` and `ecs-fargate-cicd-backend` repositories | Immutable tags, scan on push, encryption, lifecycle policy keeping the last 10 images |
| `iam.tf` | `ecs-fargate-cicd-task-execution-role` with `AmazonECSTaskExecutionRolePolicy` | Lets ECS pull images and write logs; trust limited to `ecs-tasks.amazonaws.com` **and my own account** (`aws:SourceAccount`); no task role, because the app calls no AWS APIs |
| `outputs.tf` | VPC, subnet, security group, ECR and role identifiers (Part B adds the app URL, cluster and service names, and the deployed image tag) | Values for Part B and the Jenkins pipeline |

#### Seeding ECR with SHA-tagged images

ECS services pull their image the moment they are created, so the repositories were created first with a targeted apply, then both images were built from a clean commit, tagged with the **short Git SHA** and pushed:

```bash
terraform apply -target='aws_ecr_repository.app' -target='aws_ecr_lifecycle_policy.app'

GIT_SHA=$(git rev-parse --short HEAD)
REGISTRY="$(aws sts get-caller-identity --query Account --output text).dkr.ecr.us-east-1.amazonaws.com"
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin "$REGISTRY"

docker build --pull --platform linux/amd64 --provenance=false --sbom=false \
  -t "$REGISTRY/ecs-fargate-cicd-backend:$GIT_SHA" ./backend
docker push "$REGISTRY/ecs-fargate-cicd-backend:$GIT_SHA"      # same for the frontend
```

- `--platform linux/amd64` matches Fargate's default CPU architecture.
- `--provenance=false --sbom=false` makes each tag a single plain image, so ECR's free basic scanning can scan it (see "Problems I solved").

Both repositories hold exactly one image, tagged `3b09e6e` (compressed sizes: backend 67.0 MB, frontend 30.5 MB):

![Phase 3 – SHA-tagged images in ECR](docs/screenshots/phase-03-terraform/phase-03-step-5-ecr-images.png)

#### Vulnerability scanning and remediation

ECR scanned every pushed image. The first images (`b2fb9b5`) had **29 critical/high findings**, all in base-image packages: nginx 1.30.6, plus openssl, zlib, libxml2 and libxslt in Alpine. The fix:

- upgraded the frontend to **`nginx:1.30.7-alpine`**, the stable security release;
- added `RUN apk upgrade --no-cache` to the runtime stage of both images, installing the latest Alpine security patches.

The rebuilt images (`3b09e6e`) have **0 critical/high findings**. The images grew by a few MB for the patched packages.

ECR scan results before (`b2fb9b5`) and after (`3b09e6e`) the fix. The backend's empty result means no findings; the frontend's single MEDIUM is the accepted risk below.

![Phase 3 – ECR scan before and after remediation](docs/screenshots/phase-03-terraform/phase-03-step-5-ecr-scan-before-after.png)

**Accepted risk:** CVE-2026-132779 (MEDIUM) in nginx 1.30.7. No fixed stable release was available at scan time (2026-12-01). It only affects servers configured with TLS 1.3 early data (`ssl_early_data on`). This nginx serves plain HTTP on port 80 behind the ALB with no TLS configuration at all (`grep -n "ssl\|listen" frontend/nginx.conf` shows only `listen 80;`), so the vulnerable code path is unreachable. ECR rescans every push, so it will be rechecked on each build. *Update (Phase 8): resolved. By December this finding had grown to 7 MEDIUM findings in nginx 1.30.7, and all 7 were fixed by moving to `nginx:1.30.9-alpine` (see "Seven MEDIUM findings, one pinned package" in Phase 8).*

**Trade-off:** `apk upgrade` means builds on different days can contain slightly different package versions. Every build is still captured as an immutable, SHA-tagged image and scanned on push, so what is deployed never changes silently. The fully reproducible alternative is to bump pinned base-image versions regularly with a tool such as Dependabot or Renovate.

#### Apply and verify

The plan was saved and the exact reviewed plan was applied:

```bash
terraform plan -out=tfplan      # reviewed: Plan: 17 to add, 0 to change, 0 to destroy
terraform apply tfplan          # applies exactly the saved plan
rm tfplan                       # plan files can contain sensitive values
terraform plan                  # No changes. Your infrastructure matches the configuration.
```

Part A manages 21 resources: 4 ECR (created first with `-target`), then 17 for the network, firewalls and IAM role. A follow-up plan shows no drift between the code and AWS.

![Phase 3 – terraform apply complete](docs/screenshots/phase-03-terraform/phase-03-step-6-terraform-apply.png)

The VPC resource map shows the network built by `vpc.tf`: two public subnets in two Availability Zones, both associated with `ecs-fargate-cicd-public-rt`, which routes `0.0.0.0/0` to the Internet Gateway. The unnamed route table is the VPC's automatic main route table: it has only the local route and no subnets use it, so a subnet added without an explicit association would get no internet route (a safe default).

![Phase 3 – VPC resource map](docs/screenshots/phase-03-terraform/phase-03-step-6-vpc-resource-map.png)

#### What exists after Part A

| Resource | Cost |
|---|---|
| S3 state bucket (kept permanently) | Fractions of a cent per month |
| VPC, subnets, Internet Gateway, route table, security groups, IAM role | Free |
| ECR repositories with one image each | About $0.01 per month |

Nothing in Part A is billed by the hour. It is still destroyed at the end of every session together with Part B, and rebuilt from code at the start of the next (see the teardown routine below).

### Part B – Run the app

#### Cost control: full teardown after every session

Only three things in Part B are billed by the hour: the Application Load Balancer, the running Fargate tasks, and the public IPv4 addresses they use. To pay nothing between working sessions, **everything Terraform manages is destroyed at the end of each session**, including the VPC, ECR repositories and images. Only the S3 state bucket (created outside Terraform, fractions of a cent per month) persists.

Each session therefore starts by rebuilding from code. Since Phase 8 that is one command, which adds a scan gate, the build arguments added in Phases 6–7, a drift check and a smoke test:

```bash
./scripts/bootstrap.sh
```

The manual routine it replaced (Phase 3, kept for reference):

```bash
# 1. Recreate the image repositories first (ECS needs images before services can start)
terraform apply -target='aws_ecr_repository.app' -target='aws_ecr_lifecycle_policy.app'

# 2. Rebuild both images from the current commit, push them, check the scans
#    (REGISTRY and docker login are set as in "Seeding ECR with SHA-tagged images" above)
GIT_SHA=$(git rev-parse --short HEAD)
docker build --pull --platform linux/amd64 --provenance=false --sbom=false \
  -t "$REGISTRY/ecs-fargate-cicd-backend:$GIT_SHA" ./backend      # same for the frontend
docker push "$REGISTRY/ecs-fargate-cicd-backend:$GIT_SHA"

# 3. Apply everything else, deploying that exact image tag
terraform plan -var="image_tag=$GIT_SHA" -out=tfplan
terraform apply tfplan
```

And ends with a reviewed destroy plan plus a check that nothing billable remains:

```bash
terraform plan -destroy -var="image_tag=$GIT_SHA" -out=tfdestroy   # review: N to destroy
terraform apply tfdestroy
aws elbv2 describe-load-balancers --query 'LoadBalancers[].LoadBalancerName' --output text   # must print nothing
```

**Trade-off:** each session spends about 10–15 minutes rebuilding and rescanning images, and resource IDs change every time. In return, the idle cost is effectively $0, and every session proves the whole environment can be rebuilt from code.

Approximate cost while running (us-east-1, checked 2026-12-02): Fargate 2 × (0.5 vCPU + 1 GB) ≈ $0.049/h, ALB ≈ $0.03/h, 4 public IPv4 addresses ≈ $0.02/h, **≈ $0.10/hour in total**. ALB partial hours are billed as full hours.

#### Terraform files (Part B)

| File | Defines | Why |
|---|---|---|
| `alb.tf` | Internet-facing ALB `ecs-fargate-cicd-alb` in both public subnets; target groups `ecs-fargate-cicd-frontend-tg` (port 80, health check `/`) and `ecs-fargate-cicd-backend-tg` (port 8080, health check `/api/health`); HTTP listener on port 80 forwarding to the frontend, with a rule sending `/api/*` to the backend | One public entry point; path-based routing keeps the browser on a single origin (no CORS); `ip` targets because each Fargate task has its own network interface; 30-second deregistration delay for fast deployments; invalid HTTP headers dropped |
| `cloudwatch.tf` | Log groups `/ecs/ecs-fargate-cicd-frontend` and `/ecs/ecs-fargate-cicd-backend`, 7-day retention (`log_retention_days` variable) | Fargate tasks are disposable, so container output is shipped to CloudWatch Logs; created by Terraform so the execution role never needs `logs:CreateLogGroup`, retention is capped (ECS-created groups keep logs forever) and `destroy` leaves nothing behind |
| `ecs.tf` | Cluster `ecs-fargate-cicd-cluster`; Fargate task definitions `ecs-fargate-cicd-frontend` / `-backend` (0.5 vCPU, 1 GB, `awsvpc`, `X86_64`, image tag from the `image_tag` variable, logs to CloudWatch); services `ecs-fargate-cicd-frontend-service` / `-backend-service` attached to their ALB target groups | Exact SHA-tagged images (`latest` is rejected by variable validation); rolling deployments (100% / 200%) with the circuit breaker and automatic rollback; `apply` waits for steady state, so "Apply complete" means the tasks are healthy; public IPs instead of a NAT Gateway, with inbound still ALB-only; Container Insights off to avoid paid metrics |
| `autoscaling.tf` | One scalable target and one target-tracking policy per service: 1 to 4 tasks, keeping `ECSServiceAverageCPUUtilization` near 50% (`autoscaling_*` variables) | Pay for one task when quiet and get up to four under load, automatically; scale out fast (60 s cooldown) and in cautiously (300 s) to avoid flapping; AWS manages the alarms; a variable validation ensures max ≥ min |

**Known limitation:** HTTP only. HTTPS needs a domain name and an ACM certificate, which are outside this project's scope.

#### Apply and verify (Part B)

Part B was planned against the SHA-tagged images already in ECR (`3b09e6e`; later commits changed only Terraform and docs, not the app):

```bash
terraform plan -var="image_tag=3b09e6e" -out=tfplan   # reviewed: Plan: 16 to add, 0 to change, 0 to destroy
terraform apply tfplan                                 # waits until both services are running and healthy
rm tfplan
terraform plan -var="image_tag=3b09e6e"                # No changes. Your infrastructure matches the configuration.
```

Part B adds 16 resources to Part A's 21 (37 in total). Because the ECS services use `wait_for_steady_state`, `Apply complete!` is printed only after both services have healthy tasks registered with the load balancer. New outputs give the app URL, cluster and service names (used later by Jenkins) and the deployed image tag.

![Phase 3 – Part B terraform apply](docs/screenshots/phase-03-terraform/phase-03-step-11-terraform-apply.png)

Smoke test through the load balancer:

```bash
APP_URL=$(terraform output -raw app_url)
curl -s "$APP_URL/api/guid" | jq      # {"message":"SUCCESS","guid":"..."}  (backend, via the /api/* rule)
curl -s "$APP_URL/api/health" | jq    # {"status":"ok"}
curl -s -o /dev/null -w "%{http_code}\n" "$APP_URL/"   # 200  (frontend, via the default action)
```

#### Validation on AWS

The app answers through the load balancer: **SUCCESS** plus a new GUID on every click, served entirely by ECS Fargate.

![Phase 3 – SUCCESS + GUID through the ALB](docs/screenshots/phase-03-terraform/phase-03-step-12-alb-success-guid.png)

The ALB resource map shows the routing built by `alb.tf`: listener HTTP:80, the `/api/*` rule to the backend target group, the default action to the frontend target group, and one healthy Fargate task (a private `10.0.x.x` IP) in each.

![Phase 3 – ALB resource map](docs/screenshots/phase-03-terraform/phase-03-step-12-alb-resource-map.png)

Both services are ACTIVE with 1/1 tasks running and their rollouts COMPLETED, both target groups are healthy, and each service has a 1–4 task scalable target with a 50% CPU target-tracking policy:

![Phase 3 – ECS services, target health and Auto Scaling](docs/screenshots/phase-03-terraform/phase-03-step-12-ecs-services-scaling.png)

Container output reaches CloudWatch Logs as JSON lines, including my requests and the ALB health checks every 15 seconds:

![Phase 3 – backend logs in CloudWatch](docs/screenshots/phase-03-terraform/phase-03-step-12-cloudwatch-logs.png)

#### Teardown

At the end of the session, all 37 resources were destroyed from a reviewed destroy plan, and the checks confirm nothing billable remains (only the S3 state bucket and the budget, both created outside Terraform):

```bash
terraform plan -destroy -var="image_tag=3b09e6e" -out=tfdestroy   # reviewed: Plan: 0 to add, 0 to change, 37 to destroy
terraform apply tfdestroy && rm tfdestroy
terraform state list | wc -l                                        # 0
aws elbv2 describe-load-balancers --query 'LoadBalancers[].LoadBalancerName' --output text   # (empty)
```

![Phase 3 – terraform destroy complete](docs/screenshots/phase-03-terraform/phase-03-step-12-terraform-destroy.png)

### Problems I solved

| Symptom | Cause | Fix |
|---|---|---|
| `ScanNotFoundException` right after pushing; ECR showed 3 items for one push | Docker's builder adds provenance attestations by default, so the tag pointed to an image *index* (confirmed by its media type), which ECR basic scanning doesn't scan | Deleted the seed images (immutable tags can't be overwritten), rebuilt with `--provenance=false --sbom=false` so each tag is one plain image; the scan then completed |
| ECR scan found **29 critical/high CVEs** (backend 1 critical/6 high, frontend 6 critical/16 high) | Outdated base-image packages: nginx 1.30.6, plus openssl, zlib, libxml2 and libxslt in Alpine | Triaged by package; upgraded to nginx 1.30.7 and added `apk upgrade --no-cache` to the runtime stages. Rescan: **0 critical/high**, 1 medium documented as an accepted risk |
| Pasted commands left the terminal at a `>` prompt and nothing ran | Several multi-line commands were pasted at once, leaving a quote unclosed, so bash waited for more input | Pressed Ctrl+C, then pasted one command at a time |
| `terraform plan` showed `8 to add` instead of the expected `12` after adding `ecs.tf` | The plan ran while the file was only partly saved in VS Code (a ● on the tab), so Terraform read an incomplete file | Saved the file, confirmed it held all 3 resource blocks (`grep -c '^resource "'`), and re-ran the plan: `12 to add`. Now I check that every tab shows × before planning |
| Saved plan files named `tfplan` / `tfdestroy` were not covered by `.gitignore` | The existing `*.tfplan` pattern only matches names *ending* in `.tfplan` | Added `tfplan` and `tfdestroy` to `.gitignore` and proved it with `git check-ignore -v` |

---

## Phase 4 – Jenkins Master Setup

**Goal:** build a secure, keyless Jenkins server that GitHub can trigger on every push, ready for the pipeline in Phase 5.

Jenkins runs on one EC2 instance (`ecs-fargate-cicd-jenkins`, t3.medium) in the **default VPC**, deliberately outside the Terraform stack: the app environment is destroyed after every session, while Jenkins keeps its configuration on its own disk.

### Cost control: Jenkins between sessions

| Option | Idle cost / month | Chosen |
|---|---|---|
| Stop the instance, keep an Elastic IP | ≈ $6.05 (disk + idle IP) | |
| **Stop the instance, no Elastic IP** | **≈ $2.40 (30 GB gp3 disk only)** | ✅ |
| Terminate and rebuild every session | $0, but 30–45 min of rebuild per session | |

- The instance is **stopped** at the end of every session. Its auto-assigned public IP is released, so no IP is billed while it's idle. The GitHub webhook URL is updated at the start of each session.
- An Elastic IP will be allocated only for the Phase 8 review window, when reviewers need a stable URL.
- The instance uses **standard** CPU-credit mode, so heavy builds slow down instead of adding unlimited-mode charges.
- Running cost: t3.medium $0.0416/h + public IPv4 $0.005/h ≈ **$0.05/hour** (us-east-1, checked 2026-12-06).

### Jenkins IAM role (least privilege, no access keys)

Jenkins gets its own identity: `ecs-fargate-cicd-jenkins-role`, attached to the EC2 instance through the instance profile `ecs-fargate-cicd-jenkins-profile`. The server receives short-lived, automatically rotated credentials from the instance metadata service, so **no AWS access keys are stored in Jenkins**.

| Pipeline need | Allowed actions | Scope |
|---|---|---|
| Log in to ECR | `ecr:GetAuthorizationToken` | `*` (required by AWS) |
| Push images, skip existing immutable tags, check scans | ECR layer upload/download, `PutImage`, `DescribeImages`, `DescribeImageScanFindings` | The two project repositories only |
| Register task definitions | `ecs:RegisterTaskDefinition`, `ecs:DescribeTaskDefinition` | `*` (no resource-level support) |
| Deploy and wait for stability | `ecs:UpdateService`, `ecs:DescribeServices` | The two project services only |
| Hand the execution role to ECS | `iam:PassRole` | Only `ecs-fargate-cicd-task-execution-role`, only to `ecs-tasks.amazonaws.com` |
| Find the app's URL for the post-deploy smoke test *(added in Phase 5)* | `elasticloadbalancing:DescribeLoadBalancers` (read-only) | `*` (no resource-level support) |

The policy lives in `jenkins/iam/` as a template; the account ID is filled in at apply time with `envsubst`, so it is never committed:

```bash
export ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
envsubst '$ACCOUNT_ID' < jenkins/iam/jenkins-permissions-policy.json.tpl > /tmp/jenkins-permissions-policy.json
aws iam create-role --role-name ecs-fargate-cicd-jenkins-role --assume-role-policy-document file://jenkins/iam/jenkins-trust-policy.json ...
aws iam put-role-policy --role-name ecs-fargate-cicd-jenkins-role --policy-name ecs-fargate-cicd-jenkins-policy --policy-document file:///tmp/jenkins-permissions-policy.json
aws iam create-instance-profile --instance-profile-name ecs-fargate-cicd-jenkins-profile ...
aws iam add-role-to-instance-profile --instance-profile-name ecs-fargate-cicd-jenkins-profile --role-name ecs-fargate-cicd-jenkins-role
```

The IAM policy simulator proves the boundaries: deploying the services and passing the execution role are **allowed**, while deleting a service or passing any other role is an **implicit deny**. Passing an arbitrary role would let a compromised Jenkins escalate its own privileges, so that path is closed.

![Phase 4 – Jenkins role least privilege proven with the policy simulator](docs/screenshots/phase-04-jenkins-setup/phase-04-step-1-iam-least-privilege.png)

### Jenkins security group

`ecs-fargate-cicd-jenkins-sg` (default VPC, `ManagedBy=manual`) allows only what Jenkins needs, in both directions:

| Direction | Port | Source / destination | Why |
|---|---|---|---|
| Inbound | 22 (SSH) | My IP only (`/32`) | Server administration from WSL |
| Inbound | 8080 | My IP only (`/32`) | Jenkins web UI |
| Inbound | 8080 | GitHub's webhook ranges (IPv4, from `api.github.com/meta`) | GitHub notifies Jenkins of each push |
| Outbound | 443 | Anywhere | GitHub, ECR, ECS, Jenkins plugins, Docker Hub |
| Outbound | 80 | Anywhere | Ubuntu package mirrors |

AWS's default "allow all outbound" rule was removed. DNS, the instance metadata service (role credentials) and time sync are never filtered by security groups, so they keep working.

GitHub's ranges are read live from its API and turned into rules with `jq`:

```bash
GH_PERMS=$(curl -s https://api.github.com/meta | jq -c '[{IpProtocol:"tcp",FromPort:8080,ToPort:8080,IpRanges:[.hooks[] | select(contains(":") | not) | {CidrIp:., Description:"GitHub webhooks"}]}]')
aws ec2 authorize-security-group-ingress --group-id "$SG_ID" --ip-permissions "$GH_PERMS"
```

Because my home IP can change between sessions, each session starts by checking it (`curl -s https://checkip.amazonaws.com`) and updating the two "my IP" rules if needed. In production, port 22 would be closed in favour of AWS Systems Manager Session Manager, with Jenkins in a private subnet behind a VPN.

![Phase 4 – Jenkins security group rules](docs/screenshots/phase-04-jenkins-setup/phase-04-step-2-jenkins-sg-rules.png)

### Jenkins EC2 instance

| Setting | Value | Why |
|---|---|---|
| Name / type | `ecs-fargate-cicd-jenkins`, t3.medium (2 vCPU, 4 GiB) | Enough memory for Jenkins plus Docker image builds |
| Image | Official Ubuntu Server 26.04 LTS, resolved at launch from Canonical's SSM parameter | Always the newest patched AMI; same Ubuntu release as my WSL |
| Network | Default VPC, us-east-1a, `ecs-fargate-cicd-jenkins-sg`, auto-assigned public IP | Separate from the app VPC that is destroyed every session; no idle IP charge when stopped |
| Identity | Instance profile `ecs-fargate-cicd-jenkins-profile` | Keyless AWS access with the least-privilege role |
| Metadata | IMDSv2 required, hop limit 1 | Blocks credential theft through the metadata service (SSRF) |
| CPU credits | Standard | No unlimited-mode surplus charges during heavy builds |
| Disk | 30 GiB gp3, **encrypted**, tagged `ecs-fargate-cicd-jenkins-root-volume` | Room for Docker layers; encryption at rest |
| SSH key | `ecs-fargate-cicd-jenkins-key` (ED25519), generated in WSL; only the public key was imported | The private key never left my laptop and lives outside the repo |

```bash
ssh-keygen -t ed25519 -f ~/.ssh/ecs-fargate-cicd-jenkins-key -C "ecs-fargate-cicd-jenkins"
aws ec2 import-key-pair --key-name ecs-fargate-cicd-jenkins-key --public-key-material fileb://$HOME/.ssh/ecs-fargate-cicd-jenkins-key.pub ...
aws ec2 run-instances \
  --image-id resolve:ssm:/aws/service/canonical/ubuntu/server/26.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
  --instance-type t3.medium --key-name ecs-fargate-cicd-jenkins-key \
  --subnet-id "$SUBNET_ID" --security-group-ids "$SG_ID" \
  --iam-instance-profile Name=ecs-fargate-cicd-jenkins-profile \
  --credit-specification CpuCredits=standard \
  --metadata-options HttpTokens=required,HttpEndpoint=enabled,HttpPutResponseHopLimit=1 \
  --block-device-mappings '[{"DeviceName":"/dev/sda1","Ebs":{"VolumeSize":30,"VolumeType":"gp3","Encrypted":true}}]' ...
```

![Phase 4 – Jenkins instance settings](docs/screenshots/phase-04-jenkins-setup/phase-04-step-3-jenkins-instance.png)

### Jenkins toolchain

Installed on `ecs-fargate-cicd-jenkins` so the pipeline can repeat the Phase 3 build-and-deploy routine:

| Tool | Version | Source | Used for |
|---|---|---|---|
| Java (OpenJDK JRE) | 21.0.13 | Ubuntu archive (`openjdk-21-jre`) | Runs Jenkins (Java 21+ required) |
| Jenkins LTS | 2.580.3 | Signed Jenkins apt repository (`debian-stable`) | CI/CD server, runs as the `jenkins` user under systemd |
| Docker + buildx | 29.1.3 / 0.30.1 | Ubuntu archive (`docker.io`, `docker-buildx`) | `docker build --provenance=false --sbom=false` (decision 16) |
| Git | 2.53.0 | Ubuntu archive | Checkout stage |
| AWS CLI | 2.43.3 | Official AWS installer | ECR login, push, ECS deploy |

- Java was installed **before** Jenkins, as the Jenkins documentation recommends.
- `jenkins` is in the `docker` group so builds run without `sudo`. **Trade-off:** `docker` group membership is root-equivalent on the host; acceptable for a single-purpose build server reachable only by me and GitHub. Production options are rootless Docker or isolated build agents.
- Docker and Jenkins are `systemctl enable`d, so they come back automatically after each stop/start.
- **Keyless AWS access verified as the `jenkins` user:** `aws sts get-caller-identity` returns the `ecs-fargate-cicd-jenkins-role`, `aws configure list` shows credential type `iam-role` from `imds`, and `aws ecr describe-repositories` is **AccessDenied** (not granted), proving least privilege from the server itself.

![Phase 4 – Jenkins toolchain and keyless role](docs/screenshots/phase-04-jenkins-setup/phase-04-step-4-jenkins-toolchain.png)

### Jenkins first-time setup

- **Unlocked** with the one-time password from `/var/lib/jenkins/secrets/initialAdminPassword`, read over SSH (root-only file, deleted by Jenkins after setup). This prevents anyone who finds the page from claiming the server first.
- **Suggested plugins** installed, including Pipeline, Git, GitHub (webhook trigger), GitHub Branch Source, Credentials and Matrix Authorization Strategy (per-user permissions for the read-only reviewer).
- **Admin user** `wjdvs-admin` (non-default username; long unique password kept in a password manager, never shared). Self sign-up is disabled; reviewers get their own read-only account.
- Because the public IP changes every session (no Elastic IP), the Jenkins URL is refreshed at the start of each session together with the GitHub webhook.

```bash
ssh -i ~/.ssh/ecs-fargate-cicd-jenkins-key ubuntu@"$JENKINS_IP" 'sudo test -f /var/lib/jenkins/secrets/initialAdminPassword && echo "unlock file still there" || echo "unlock file removed"'
# unlock file removed
```

![Phase 4 – Jenkins dashboard after setup](docs/screenshots/phase-04-jenkins-setup/phase-04-step-5-jenkins-dashboard.png)

### GitHub access: read-only fine-grained token

The repository was private while the project was built, so Jenkins clones it with a **fine-grained personal access token** limited to exactly what the Checkout stage needs. (A public repository needs no token; it is removed after publishing, see "Security audit before going public" in Phase 8.)

| Setting | Value |
|---|---|
| Token | `ecs-fargate-cicd-jenkins-read`, expires after 60 days |
| Repository access | Only `WJDVS/aws-ecs-fargate-cicd` |
| Permissions | Contents: **read-only**, Metadata: read-only; everything else **no access** |
| Stored as | Jenkins credential `github-pat` (Username with password), encrypted on disk, masked in logs |

- The webhook is created by hand (not by Jenkins), so the token never needs admin or write rights.
- Verified with Jenkins's Git connection check (while the repository was private): without the credential the repository is refused (*Authentication failed*); with `github-pat` the check passes.
- The value is never written to a file, terminal or screenshot; `credentials.xml` stores it encrypted (`{…}`).
- Alternative considered: a read-only **deploy key** (SSH, single repository, no expiry). The fine-grained token was chosen for HTTPS on port 443 and a built-in expiry.

![Phase 4 – fine-grained GitHub token permissions](docs/screenshots/phase-04-jenkins-setup/phase-04-step-6-github-token-permissions.png)

![Phase 4 – token stored as a Jenkins credential](docs/screenshots/phase-04-jenkins-setup/phase-04-step-6-jenkins-credential.png)

### Read-only reviewer account (matrix-based security)

Reviewers get their own login; the admin account is never shared. Authorization moved from "logged-in users can do anything" to **matrix-based security** (Matrix Authorization Strategy plugin):

| User | Permissions | Result |
|---|---|---|
| `wjdvs-admin` | Overall/Administer | Full control (me only) |
| `reviewer` | Overall/Read, Job/Read, View/Read | Sees jobs, build history and console logs; cannot build, configure, browse workspaces, see credentials or manage Jenkins |
| Anonymous / Authenticated Users | None | Only the login page; no permission just for being logged in |

Verified as `reviewer` in a private browser window: no New Item / Build Now / Configure, and `/manage/` returns *Access Denied* ("reviewer is missing a permission, one of Overall/Manage, Overall/Administer is required"). The admin row was added **before** saving to avoid locking out administration; break-glass recovery is editing `config.xml` over SSH.

The server-side check is the source of truth, not the UI: it confirms exactly one administrator, three read permissions for the reviewer and **no** `anonymous` entries.

```bash
sudo grep -oE "<permission>USER:[^<]+</permission>" /var/lib/jenkins/config.xml
# USER:hudson.model.Hudson.Administer:wjdvs-admin
# USER:hudson.model.Hudson.Read:reviewer
# USER:hudson.model.Item.Read:reviewer
# USER:hudson.model.View.Read:reviewer
sudo grep -c ":anonymous</permission>" /var/lib/jenkins/config.xml
# 0
```

![Phase 4 – matrix-based authorization](docs/screenshots/phase-04-jenkins-setup/phase-04-step-7-matrix-authorization.png)

![Phase 4 – reviewer denied access to Manage Jenkins](docs/screenshots/phase-04-jenkins-setup/phase-04-step-7-reviewer-access-denied.png)

### GitHub webhook (push events, signed)

GitHub notifies Jenkins the moment I push, instead of Jenkins polling every few minutes:

| Setting | Value |
|---|---|
| Payload URL | `http://<jenkins-public-ip>:8080/github-webhook/` (trailing slash required) |
| Content type | `application/json` |
| Events | **Push only** (no pull-request builds, so forks can never run code on Jenkins once the repository is public) |
| Secret | Random 64-hex value (`openssl rand -hex 32`), stored in Jenkins as the Secret-text credential `github-webhook-secret`; GitHub signs every payload (HMAC-SHA256) and Jenkins rejects unsigned or mis-signed requests |

- **Two layers:** the security group only admits GitHub's webhook ranges (and my IP) on port 8080, and the shared secret proves each payload came from this repository.
- Verified: the `ping` and a real `push` delivery both show **200** in GitHub's *Recent Deliveries*, and the Jenkins log shows the events arriving. Builds start once the pipeline job enables the GitHub hook trigger (Phase 5).
- **Forged requests are refused:** sent from my own IP (allowed by the security group), a request with no signature and one with a fake signature both return **400**. Getting past the firewall is not enough without the secret.
- **Session routine:** the instance has a new public IP after every start, so each session updates **Manage Jenkins → System → Jenkins URL** and the webhook's **Payload URL** (the secret stays the same).

![Phase 4 – GitHub webhook deliveries](docs/screenshots/phase-04-jenkins-setup/phase-04-step-8-webhook-deliveries.png)

### Problems I solved

| Symptom | Cause | Fix |
|---|---|---|
| Cost review found an Elastic IP I wasn't using | An unattached Elastic IP is billed every hour it stays allocated, even with nothing attached | Released it, scanned every region for others, and chose "stop the instance, no Elastic IP" (Option B) for Jenkins |
| The Jenkins security group still allowed all outbound traffic after adding the 443/80 rules | AWS adds an "allow all" (`-1`) egress rule to every new group, and the command that revokes it hadn't been run | Ran the revoke, then confirmed with `describe-security-groups` that only 443 and 80 remain |
| `$JENKINS_IP` was empty in commands run on the server | Shell variables exist only in the shell that set them; they don't travel over SSH | Run those commands from WSL (`ssh … ubuntu@"$JENKINS_IP" '…'`), where the variable is set |
| A screenshot was missing from a commit; `git status` showed `??` | The image was saved after `git add`, so it was never staged | Added and committed it separately; now I save screenshots first and check `git status --short` before committing |
| Jenkins couldn't clone: `403 Write access to repository not granted` | The fine-grained token had only the Metadata permission; GitHub's message says "write" but reading code needs **Contents** | Added Contents: read-only (still no write access); the Git connection check then passed |
| Build failed: `couldn't find remote ref refs/heads/master` | Jenkins jobs default to `*/master`; this repository uses `main` | Set the Branch Specifier to `*/main` |
| After enabling matrix security, `config.xml` still granted `Hudson.Administer` to `anonymous` | The Anonymous row in the matrix still had Administer ticked | Unticked it and saved; `grep -c ":anonymous</permission>"` now returns 0. The server file, not the UI, is the source of truth |

---

## Phase 5 – Create & Push Jenkinsfile

**Goal:** turn the Phase 3 build-and-deploy routine into a pipeline in Git (`jenkins/Jenkinsfile`) that Jenkins runs automatically on every push to `main`.

### Deployment ownership: Terraform builds the platform, Jenkins deploys the app

Every setting needs exactly one owner; if two tools change it, they undo each other (drift). Once Jenkins deploys new images, a later `terraform apply` would otherwise switch the services back to the image Terraform knows about. Decision:

| Owner | Owns | How |
|---|---|---|
| Terraform | The platform: network, ALB, cluster, services, the **first** task-definition revision (created at bootstrap from `image_tag`) | `terraform apply` |
| Jenkins | **Deployments:** new task-definition revisions with each commit's SHA-tagged images, and pointing the services at them | `register-task-definition` + `update-service` |
| Application Auto Scaling | The number of running tasks | Target tracking at 50% CPU |

In `terraform/ecs.tf` the services now ignore both attributes owned elsewhere:

```hcl
lifecycle {
  ignore_changes = [desired_count, task_definition]
}
```

- **Why not let Jenkins run Terraform?** Jenkins would need rights over every resource Terraform manages plus access to the state file. Keeping Terraform off Jenkins means its role stays the least-privilege one built in Phase 4 (register task definitions, update two services, pass one role).
- **Trade-off:** Terraform no longer shows which image is live; ECS does (`describe-services`). The `deployed_image_tag` output now describes only the bootstrap tag.
- Revisions registered by Jenkins aren't managed by Terraform, so they remain listed after `terraform destroy`. They are free and are superseded by new revisions in the next session.

![Phase 5 – Terraform ignores task_definition so Jenkins owns deployments](docs/screenshots/phase-05-jenkinsfile/phase-05-step-0-deployment-ownership.png)

### The pipeline: `jenkins/Jenkinsfile`

The pipeline is written as code (a declarative Jenkinsfile) and lives in the repository next to the app, so it is versioned and reviewed like any other change. If the Jenkins server were lost, a new one would rebuild the same pipeline from Git.

| Setting | Value | Why |
|---|---|---|
| `agent any` | The Jenkins server itself | Single-node setup; production would use separate build agents |
| `disableConcurrentBuilds()` | One build at a time | Two deployments must never race each other |
| `timeout(30 min)` | Builds are aborted after 30 minutes | A stuck build can't run (and bill) forever |
| `buildDiscarder` | Keep the last 20 builds | Bounded disk use on the 30 GB volume |
| `environment` | Region, name prefix, cluster | One place for shared values; **no account ID**, which is looked up at run time |

Stages are added one at a time, and each is proven by a real run before the next is written.

**Preflight** checks, before any build work:
- the tools exist (Git, AWS CLI, Docker, buildx, jq);
- Jenkins is running as `ecs-fargate-cicd-jenkins-role`. Only the role name is printed: the full ARN contains the account ID, and reviewers can read every console log;
- both ECS services are `ACTIVE`, so a run against a torn-down stack fails in seconds with a clear message instead of halfway through a deployment.

**Checkout** records the short commit SHA (`git rev-parse --short=7 HEAD`), the same 7-character form the bootstrap uses:
- it becomes the tag for every image and task-definition revision the build creates, so any running container can be traced back to the exact commit;
- it is validated with the same rule as Terraform's `image_tag` (7–40 hex characters, never `latest`);
- each build is named `#<number> - <sha>` and described with the commit message, so the build history reads like the Git log.

![Phase 5 – Checkout stage: builds named after their commit SHA](docs/screenshots/phase-05-jenkinsfile/phase-05-step-3-checkout-sha.png)

**Build** builds both images on the Jenkins server with exactly the flags used for the manual bootstrap (`--pull --platform linux/amd64 --provenance=false --sbom=false`):
- images get a **local** tag only (`ecs-fargate-cicd-<app>:<sha>`). The ECR address contains the account ID, so it is added later, in the Push stage, with command logging turned off;
- each image carries the full commit SHA as a label (`org.opencontainers.image.revision`), so the image itself records where it came from;
- the stage fails if an image is not `linux/amd64`, the architecture Fargate runs;
- the first run on the server downloads the base images and installs dependencies from scratch; later runs reuse Docker's layer cache when only the code changed.

![Phase 5 – Build stage: both images built and tagged with the commit SHA](docs/screenshots/phase-05-jenkinsfile/phase-05-step-4-build-images.png)

**Push** sends both images to ECR and gates them on ECR's vulnerability scan:
- the ECR address (`<account-id>.dkr.ecr.us-east-1.amazonaws.com`) is built at run time. Command tracing is off for the whole stage, and any error output is shown with the account ID replaced by `<account-id>`, so the address never appears in a log;
- login uses `aws ecr get-login-password | docker login --password-stdin` (a 12-hour token from the instance role, never printed), and Jenkins logs out of ECR when the stage ends;
- ECR tags are immutable, so a tag that already exists (for example when the same commit is built twice) is **skipped** instead of failing the build;
- after the push, the stage waits for the scan and **fails the build if either image has CRITICAL or HIGH findings**, so a vulnerable image can never reach the deploy stages. MEDIUM and LOW findings are shown in the log for triage.

![Phase 5 – Push stage: images pushed to ECR and the scan gate passed](docs/screenshots/phase-05-jenkinsfile/phase-05-step-5-push-scan-gate.png)

Building the same commit again (**Build Now**) proves the stage is idempotent: both pushes are skipped because the tags already exist, and the scan gate still passes:

![Phase 5 – Push stage re-run: existing tags skipped](docs/screenshots/phase-05-jenkinsfile/phase-05-step-5-push-skipped.png)

**Register** creates a new ECS task-definition revision for each app. ECS doesn't run "an image"; it runs a task definition, a versioned recipe that names the image, CPU, memory, ports, logging and execution role:
- the new revision is a copy of the latest one with **only the image changed** to this commit's SHA tag, so CPU, memory, ports, logging and the execution role stay exactly as Terraform defined them; a check confirms the swap before registering;
- fields that `describe-task-definition` returns but `register-task-definition` rejects (ARN, revision number, status, registration time and so on) are removed with `jq`;
- if the latest revision already uses this image (the same commit built again), it is reused instead of registering a duplicate;
- registering a revision deploys nothing: the services keep running their current revision until the Deploy stage. Every old revision stays available, which is what makes rollback possible;
- only `family:revision` is printed (for example `ecs-fargate-cicd-backend:3`): full ARNs and image addresses contain the account ID.

![Phase 5 – Register stage: new task-definition revisions with the commit's image](docs/screenshots/phase-05-jenkinsfile/phase-05-step-6-register-taskdef.png)

**Smoke-test permission (added for Deploy).** After deploying, the pipeline opens the app the way a user would. The load balancer is rebuilt every session, so its address changes; the pipeline looks it up by name (`ecs-fargate-cicd-alb`) at run time. That needs one new **read-only** permission, `elasticloadbalancing:DescribeLoadBalancers`, added to the Jenkins role's policy template in `jenkins/iam/`. AWS doesn't support restricting this action to one load balancer, so its scope is `*`; it can list load balancers but not change them. The policy simulator confirms it is allowed while changing or deleting a load balancer is still an implicit deny:

![Phase 5 – Jenkins role: read-only load balancer lookup added, changes still denied](docs/screenshots/phase-05-jenkinsfile/phase-05-step-7-iam-describe-lb.png)

**Deploy** switches the services to the new revisions and proves the result:
- `aws ecs update-service --task-definition <family:revision>` points each service at the revision from Register. ECS then runs a **rolling deployment**: it starts tasks with the new image, waits until the load balancer reports them healthy, and only then stops the old ones, so the app stays up throughout (minimum 100% / maximum 200% from Phase 3);
- `aws ecs wait services-stable` waits until both services have settled (up to 10 minutes);
- a service that the **circuit breaker** rolled back is also "stable", so the stage then checks that each service really runs the new revision and that its deployment's `rolloutState` is `COMPLETED`, and fails otherwise;
- a **smoke test** looks up the load balancer by name, calls `/api/guid` (must return `SUCCESS`, with a few retries) and `/` (must return HTTP 200), the same check this project uses in every phase;
- if a service already runs the target revision (the same commit built again), the update is skipped and the checks still run.

Because Terraform ignores `task_definition` (decision in "Deployment ownership"), `terraform plan` still reports **No changes** after Jenkins deploys a newer revision: Terraform keeps the platform, Jenkins owns what runs on it.

![Phase 5 – Deploy stage: services updated, rollout completed, smoke test SUCCESS, Terraform unchanged](docs/screenshots/phase-05-jenkinsfile/phase-05-step-7-deploy.png)

Building the same commit again skips both updates, because the services already run the target revisions, and still verifies the rollout and the app:

![Phase 5 – Deploy stage re-run: updates skipped, app verified](docs/screenshots/phase-05-jenkinsfile/phase-05-step-7-deploy-rerun.png)

`jq` 1.8.1 (JSON processor, used to edit task definitions) was added to the Jenkins server for this phase: `sudo apt-get install -y jq`.

### Pipeline job `ecs-fargate-cicd-pipeline`

| Setting | Value | Why |
|---|---|---|
| Type | Pipeline (not Multibranch) | Builds one branch only; there is no pull-request or fork discovery to switch off |
| Trigger | **GitHub hook trigger for GITScm polling** | The signed webhook from Phase 4 starts a build on every push |
| Definition | Pipeline script from SCM: `https://github.com/WJDVS/aws-ecs-fargate-cicd.git`, credential `github-pat` | The Jenkinsfile is read from the repository, never typed into Jenkins |
| Branch | `*/main` | Only pushes to `main`, which only I can make, are built. Once the repository is public, nobody else's code can run on Jenkins |
| Script path | `jenkins/Jenkinsfile`, lightweight checkout | Jenkins fetches only the Jenkinsfile to read the pipeline, then checks out the commit |

- The first build was started by hand (**Build Now**): Jenkins learns which repository and branch the job watches from its first run, and only then matches incoming webhooks to it.
- The next push started a build on its own (*Started by GitHub push by WJDVS*), and Preflight passed: tools present, identity `ecs-fargate-cicd-jenkins-role`, both services `ACTIVE`.
- The temporary `credential-check` job from Phase 4 was deleted.

![Phase 5 – first webhook-triggered run: Preflight passed](docs/screenshots/phase-05-jenkinsfile/phase-05-step-2-first-run-preflight.png)

### End-to-end proof: a visible change goes live by itself

One line was added to the page (*"Deployed automatically by Jenkins on every push to main"*) and pushed. Nothing else was done by hand:

`git push` → signed webhook → Jenkins → build → scan gate → ECR → new task-definition revision → rolling deployment → smoke test → live page

- Commit `44fe94e` was live **under 4 minutes** after the push (the whole build took 3 min 38 sec), with no downtime: ECS started the new tasks, waited for them to pass the load balancer's health checks, and only then stopped the old ones.
- The task definition the frontend service runs points at the image tagged `44fe94e`, the same short SHA as the commit: what runs in AWS is exactly what was pushed.
- The `reviewer` account can see the build and its log, but cannot start, change or configure anything.

![Phase 5 – end to end: before, after, and the build that deployed it](docs/screenshots/phase-05-jenkinsfile/phase-05-step-8-end-to-end.png)

**Known limitation:** every push to `main` rebuilds and redeploys, even when only documentation changed. The images come entirely from Docker's cache, but the new commit SHA still produces new tags, new revisions and a rolling deployment of about 3 minutes. Skipping the build and deploy when only docs change is planned for Phase 8. *Resolved in Phase 8: see "Docs-only pushes skip the deploy".*

### Problems I solved

| Symptom | Cause | Fix |
|---|---|---|
| The first push after creating the job started no build, although GitHub showed the webhook delivered (200) | The GitHub hook trigger matches a webhook to a job using the repository and branch it learned from a previous run, and a new job has never run | Started the first build by hand (**Build Now**); every push since has started a build by itself |
| With command tracing on (`set -x`), the shell would have printed the ECR address, which contains the AWS account ID, in a log that reviewers can read | Tracing prints every command *after* variables are filled in, so any variable holding the address or a full ARN appears in the log | Turned tracing off (`set +x`) in the Push, Register and Deploy stages and wrote each log line deliberately: errors are shown with the account ID replaced by `<account-id>`, and only `family:revision` is printed instead of full ARNs |
| The scan gate failed with `ScanNotFoundException` straight after a successful push | ECR starts a basic scan about 10 seconds after the push, and the CLI's scan waiter fails at once if the scan hasn't started yet. `describe-images` was no help: it shows no scan status at all for basic scanning | Checked the cause before changing code (single plain image, `scanOnPush` on, scan `COMPLETE` a few seconds later), then made the stage poll `describe-image-scan-findings` every 10 seconds for up to 5 minutes. It now reports "scan complete after about 10 seconds of waiting" |
| Redelivering an old webhook from GitHub started no build | The hook trigger builds only commits it hasn't built before, and that commit had already been built (in a run that failed because the stack was down) | Used **Build Now** to rebuild the same commit; the idempotent stages skipped the work that was already done |
| `docker image ls` on the Jenkins server failed with `permission denied` over SSH as `ubuntu` | Only the `jenkins` user is in the `docker` group (membership is root-equivalent, so it was kept to the one user that needs it) | Used `sudo docker …` for manual checks instead of adding `ubuntu` to the group |

---

## Phase 6 – Deploy & Validate

**Goal:** prove the deployed system from the outside and from the AWS side, not only from the pipeline's own log, and practise what happens when a release goes wrong.

### Which commit is live? The app tells you

- Jenkins passes the short commit SHA into the backend image at build time (`docker build --build-arg APP_VERSION=<commit-sha>`). The Dockerfile stores it as the environment variable `APP_VERSION`, declared after every other step, so a new commit changes only one tiny layer and everything above it stays cached.
- `/api/guid` returns it as `"version"`, and the page shows it under the GUID. Anyone with a browser can match the live app to a commit on GitHub. Locally, without the build argument, it shows `dev`.
- The Deploy stage's smoke test now also checks that the live backend reports **the commit this build deployed**, so a stale or wrong image fails the build even when it answers SUCCESS.
- The manual bootstrap passes the same build argument for the backend, so the bootstrap image reports its version too.

![Phase 6 – the live commit, on the page and in the pipeline's smoke test](docs/screenshots/phase-06-deploy-validate/phase-06-step-1-live-version.png)

### Validation from the AWS side

The pipeline's log says the deployment worked; this checks the same release from AWS itself, following one commit through every layer. Output that contains ARNs is passed through the same account-ID redaction the pipeline uses, and revisions are shown as `family:revision`.

| Link in the chain | Checked with | What it proved |
|---|---|---|
| Commit → ECR image | `ecr describe-images` | One immutable image per build, tagged with its commit, in push order: the bootstrap image, then one per pipeline run |
| Image → scan | `ecr describe-image-scan-findings` | The live images passed the scan gate (backend: no findings; frontend: 7 MEDIUM, triaged) |
| Image → task definition → service | `ecs describe-services` + `describe-task-definition` | Both services run the revision whose image tag equals the latest commit |
| Rollout | Service events and deployments | ECS started the new task, registered it with the load balancer, then drained and stopped the old one; a single `PRIMARY` deployment, `COMPLETED` |
| Task → load balancer | `ecs describe-tasks` + `elbv2 describe-target-health` | The only healthy target is the new task's private IP |
| Task → logs | CloudWatch Logs stream `ecs/backend/<task-id>` | The task's first log line is `Backend listening on port 8080 (version <commit>)`, followed by ALB health checks and my own request |

![Phase 6 – service, revision, image, scan and rollout events](docs/screenshots/phase-06-deploy-validate/phase-06-step-2-ecr-ecs-chain.png)

![Phase 6 – the new task is the healthy target, and its log names its version](docs/screenshots/phase-06-deploy-validate/phase-06-step-2-target-logs.png)

### Failure drill: a broken release is caught and rolled back automatically

To prove the safety nets work, a release with a deliberately broken health check (`/api/health` answering HTTP 500) was pushed to `main`:

- **The load balancer never sent it traffic.** A target only receives requests after it passes health checks, and the new backend tasks never did.
- **ECS rolled back on its own.** Each new task failed its health checks and was stopped; after about 7 minutes the **deployment circuit breaker** marked the deployment failed and rolled back to the previous revision. The service events show only the new tasks being stopped: the previous task kept serving throughout.
- **The pipeline failed the build with the reason.** The Deploy stage saw the service running the previous revision instead of the one it deployed, printed ECS's own events (account ID redacted) and stopped with `Finished: FAILURE`.
- **Users kept getting the previous version.** A loop calling the app every 5 seconds got `HTTP 200` from the previous release right before and right after the drill.
- **The fix went through Git.** `git revert` added a new commit undoing the broken one (history keeps both the mistake and the fix). The pipeline deployed it like any other commit: the backend went straight from the rolled-back revision to the fixed one, and the fixed release answered every check.

A rollback can take longer than one 10-minute wait, so the Deploy stage now waits up to 20 minutes and prints the service's latest events whenever a deployment doesn't complete.

![Phase 6 – broken release: rolled back by the circuit breaker, build failed, users unaffected](docs/screenshots/phase-06-deploy-validate/phase-06-step-3-failure-drill.png)

![Phase 6 – the revert deployed by the pipeline: backend back from the rolled-back revision, fixed release live](docs/screenshots/phase-06-deploy-validate/phase-06-step-3-revert-green.png)

### Rollback runbook

A release that fails its health checks is rolled back by ECS on its own (see the failure drill). For anything else, for example a release that passes its health checks but behaves wrongly, there are two tested routes, written up step by step in [`docs/runbooks/rollback.md`](docs/runbooks/rollback.md):

| Route | How | Time | When |
|---|---|---|---|
| Fast rollback | Point the service at a previous task-definition revision: `aws ecs update-service --task-definition <family>:<revision>` | About 3 minutes, no build | Users are affected now |
| Revert in Git | `git revert <bad-commit>` and push; the pipeline redeploys | One normal build | The standard fix, and always the follow-up to a fast rollback |

- **Tested:** the backend was rolled back by hand from `:21` to `:20`. A loop calling the app every 5 seconds got `HTTP 200` throughout; for a short time the answers alternated between both versions while both tasks were healthy.
- **Git stays the source of truth:** a manual rollback makes AWS differ from `main`, so the next pipeline run puts `main` back. The very next pipeline run proved it, moving the backend from the rolled-back `:20` straight to the latest commit of `main`.
- Rollback works because every revision stays registered and points to an immutable image tagged with its commit.

![Phase 6 – manual rollback to the previous revision, with no failed requests](docs/screenshots/phase-06-deploy-validate/phase-06-step-4-manual-rollback.png)

### A flaky check, found and fixed

Two builds (#33 and #36) went red although nothing was wrong. ECS's events showed a normal rolling deployment (new task started and healthy, old task drained, no failure, no rollback), and a CLI check a few minutes later showed the same rollout `COMPLETED`.

- **Cause:** `aws ecs wait services-stable` reports success as soon as one deployment is left with the right number of tasks; ECS marks that deployment's `rolloutState` as `COMPLETED` up to a minute or two later. The verify step asked too early.
- **Fix:** if the service already runs the revision just deployed but the rollout is still `IN_PROGRESS`, the stage waits for `COMPLETED` (checking every 10 seconds, for up to 3 minutes). If the service runs a different revision, the deployment was rolled back, and the build fails at once, as in the failure drill.
- **Tested:** the new check was run against simulated states before it was committed (finishes after a delay, already finished, rolled back, never finishes), and the following builds deployed green.
- **Why it mattered:** a check that sometimes fails healthy releases teaches people to ignore red builds, and then a real failure gets ignored too.

![Phase 6 – the verify step after the fix: rollout COMPLETED, build green](docs/screenshots/phase-06-deploy-validate/phase-06-step-3-verify-race-fix.png)

### Problems I solved

| Symptom | Cause | Fix |
|---|---|---|
| Two builds (#33 and #36) failed in the verify step with `rollout IN_PROGRESS`, although the deployment was healthy | `aws ecs wait services-stable` returns as soon as one deployment with the right task count is left; ECS marks the rollout `COMPLETED` up to a minute or two later, and the check read it too early | Proved the cause first (the events showed a normal rollout; the same rollout read `COMPLETED` minutes later), then made the verify step wait for `COMPLETED` when the target revision is already running. A rolled-back service still fails at once |
| A failed release could outlast the Deploy stage's wait and end with a vague timeout instead of the real reason | One `aws ecs wait services-stable` call gives up after 10 minutes (40 checks, 15 seconds apart), while the circuit breaker needs several failed task attempts before it rolls back | Wait up to twice (20 minutes, inside the 30-minute build timeout) and print the service's latest events whenever a deployment doesn't complete. In the drill the rollback took about 7 minutes and its events appeared in the build log |
| A log line I used as evidence belonged to an earlier request, and the command also printed `None` | CloudWatch Logs, ECS events and Jenkins build pages show UTC while my terminal shows New York time; `filter-log-events` with `--query` applies the query to each page of results, so it returned an older match and then an empty page | Recorded the request time in UTC (`date -u`) and used `aws logs tail --since 2m --filter-pattern …`, which handles paging itself. The log line then matched the request to the same second |

---

## Phase 7 – Load Test & Scaling Validation

**Goal:** prove that Auto Scaling works: put real load on the app, watch ECS add tasks while the app keeps answering, then stop the load and watch ECS remove them again.

### The scaling setup, before the test

Terraform (`autoscaling.tf`, Phase 3) gives each ECS service a **scalable target** of 1 to 4 tasks and a **target-tracking policy** that keeps the service's average CPU near **50%**, like a thermostat. AWS creates and manages two CloudWatch alarms per policy:

| Alarm | Fires when | Action |
|---|---|---|
| AlarmHigh | CPU above 50% for 3 one-minute periods | add tasks (cooldown 60 s: scale out quickly) |
| AlarmLow | CPU below 45% for 15 one-minute periods | remove tasks (cooldown 300 s: scale in cautiously, to avoid flapping) |

Before the test, both services ran 1 task with the backend's CPU near idle. AlarmLow showed `ALARM`, which is expected at the minimum of 1 task: there is nothing to remove. Recording this first separates "the setup is wrong" from "the load was too small" if a test shows no scaling.

![Phase 7 – scaling targets, policies, alarms and task counts before the load test](docs/screenshots/phase-07-load-test/phase-07-step-1-autoscaling-config.png)

### Baseline: light traffic, no scaling

The load generator is **siege**, installed on the Jenkins server in us-east-1 (close to the ALB, so the test measures the app and not a home connection; in production this would be a separate load-generator machine). A URL file sends each request at random to the page (`/`) or the API (`/api/guid`), so both services get traffic. Like a browser, siege also downloads the page's JavaScript and CSS files.

Baseline: 5 simulated users, each pausing up to 1 second between requests, for 60 seconds (`siege -c 5 -d 1 -t 60S -i -f siege-urls.txt`):

| Measure | Result |
|---|---|
| Transactions | 898 (page, assets and API), availability 100.00%, 0 failed |
| Response time | average under 0.01 seconds, longest 0.06 seconds |
| Backend CPU during the run | highest one-minute average 1.30% (target 50%) |
| Tasks | 1 per service before and after: light traffic does not trigger scaling |

This is the "normal" the load test in the next step is compared against.

![Phase 7 – siege baseline: 898 transactions, 100% availability, 0 failed](docs/screenshots/phase-07-load-test/phase-07-step-2-siege-baseline.png)

![Phase 7 – backend CPU peaked at 1.30% during the siege minute (22:13); both services stayed at one task](docs/screenshots/phase-07-load-test/phase-07-step-2-baseline-cpu.png)

### Before the load test: the scan gate found a stale cache

The same commit that scanned clean on Monday showed **4 HIGH findings in both images** three days later: CVE-2026-38753, CVE-2026-38754, CVE-2026-38755 and CVE-2026-124747, all in Alpine's `busybox` `1.37.0-r32` (bugs in its `awk` and shell). Alpine had already shipped a fixed `1.37.0-r35`.

- **Why the images didn't get it:** both Dockerfiles run `apk upgrade` to install new patches, but Docker reuses a cached layer whenever the instruction and the layer below it are unchanged. `--pull` only refreshes the base image, so the "upgrade" layer stayed frozen at the day it was first built, on my laptop and on Jenkins alike (`RUN apk upgrade --no-cache … CACHED`).
- **Fix:** a build argument `APK_REFRESH`, set by Jenkins to the current UTC date and used in the `RUN apk upgrade` line, makes Docker rebuild that layer once a day. A local test build with today's date installed `busybox-1.37.0-r35`.
- **Trade-off:** the first build each day takes about a minute longer, because the backend's dependency layer is rebuilt too; later builds that day stay cached.
- **Gap noted for Phase 8:** the manual bootstrap has no scan gate of its own, so these images were briefly deployed before the pipeline caught them. *Closed in Phase 8: `scripts/bootstrap.sh` stops on CRITICAL or HIGH findings before anything billable is created.*
- **Result (build #42):** Jenkins rebuilt the layer (`Alpine package refresh: 2026-12-18`) and upgraded `busybox` from `1.37.0-r31` to `1.37.0-r35`, along with OpenSSL, zlib and other libraries frozen since early December. The scan gate passed with **no HIGH findings** (backend none, frontend 7 MEDIUM as before), and the patched images went live: `Live backend version: 058577b`.

![Phase 7 – daily package refresh: busybox patched, scan gate passed, patched release live](docs/screenshots/phase-07-load-test/phase-07-step-0-fresh-alpine-patches.png)

### Load test: scale-out under heavy traffic

50 simulated users sending requests with no pause for 12 minutes, about 80% to the API (`siege -b --no-parser -c 50 -t 12M -i -f siege-urls-load.txt`; `--no-parser` keeps siege from downloading the page's JavaScript on every request, so the load is CPU, not bandwidth):

| Measure | Baseline | Under load |
|---|---|---|
| Transactions | 898 in 1 minute | 1,615,116 in 12 minutes (about 2,240 per second) |
| Availability | 100.00% | 100.00%, 0 failed |
| Average response time | under 0.01 s | 0.02 s (longest 2.10 s) |
| Backend CPU (highest one-minute average) | 1.30% | 57.41% |
| Backend tasks | 1 | 1 → 3 |

- With one task, the backend's CPU stayed above the 50% target for six one-minute periods in a row. About 6 minutes after the load started (21:58:47, New York time), AlarmHigh fired and Application Auto Scaling set the desired count to 2 (`Setting desired count to 2.`). The new task was running and healthy about 30 seconds later.
- With two tasks the average fell to about 35–37%, yet a third task was added at 22:01:47 (`Setting desired count to 3.`). CloudWatch delivers the metric a minute or two late, so the policy was most likely still reacting to the minutes above 50%. Adding a little too much, briefly, is the deliberate trade-off of target tracking: scale out fast, scale in slowly.
- The app never failed: 1.6 million requests, 0 errors, while ECS added two tasks and the load balancer started sending them traffic as soon as they passed their health checks.
- One task handled about 2,240 requests per second at about 55% CPU; the limit was the load generator, not the app.
- The frontend stayed at 1 task: serving a small static page costs little CPU, so each service scales on its own load.

![Phase 7 – backend scaled out from 1 to 3 tasks under load; scaling activities](docs/screenshots/phase-07-load-test/phase-07-step-3-scale-out.png)

![Phase 7 – siege under load and backend CPU per minute](docs/screenshots/phase-07-load-test/phase-07-step-3-siege-under-load.png)

### Scale-in: back to one task after the load

| Time (New York) | Backend tasks | What happened |
|---|---|---|
| 22:04 | 3 | siege stopped; CPU fell to near 0 |
| about 22:19 | 3 → 2 | AlarmLow had seen 15 low one-minute periods, about 15 minutes after the load ended |
| about 22:25 | 2 → 1 | the next scale-in step, about 6 minutes later (300-second cooldown) |
| from 22:26 | 1 | back at the minimum; the alarms returned to their starting state |

- **Asymmetric by design:** scale-out added two tasks within about 3 minutes of crossing the target; scale-in waited 15 minutes and then removed one task at a time. Adding capacity late costs users; removing it late costs cents, so `autoscaling.tf` sets a 60-second scale-out cooldown and a 300-second scale-in cooldown.
- **No interruption:** each removed task was drained from the load balancer (30-second deregistration delay) before it stopped, so requests in progress could finish.

![Phase 7 – scale-in: backend back from 3 tasks to 1, one step at a time](docs/screenshots/phase-07-load-test/phase-07-step-4-scale-in.png)

### Rerunning the load test

The whole test is one script, [`loadtest/run-siege.sh`](loadtest/run-siege.sh), run from WSL with the app stack applied and Jenkins running:

```bash
loadtest/run-siege.sh baseline     # 5 users, up to 1 s pause each, 60 seconds
loadtest/run-siege.sh load         # 50 users, no pause, 12 minutes (scale-out test)
loadtest/run-siege.sh load 2M      # the load profile for a shorter time
```

- It looks up the Jenkins server's IP and the load balancer's address at run time (both change every session), writes the URL list on the Jenkins server over SSH and runs siege there, returning only the summary.
- It prints no IP addresses, load balancer address or account ID, so its output is safe to share.
- `set -euo pipefail` stops it at the first failure; a wrong argument exits with a usage message (code 2), and a missing stack or stopped server exits with a clear message (code 1).
- Watch the scaling while it runs with the `describe-services` loop and check the result with `describe-scaling-activities`, as shown above.
- **Tested:** the baseline profile reproduced the Phase 7 baseline (100.00% availability, 0 failed).

![Phase 7 – the load-test script: argument checks and a baseline run](docs/screenshots/phase-07-load-test/phase-07-step-5-run-siege-script.png)

### Problems I solved

| Symptom | Cause | Fix |
|---|---|---|
| A commit that scanned clean showed 4 HIGH findings (Alpine's `busybox`) three days later, and the scan gate blocked deployments | ECR's vulnerability database had added the busybox CVEs, and Docker had reused the `apk upgrade` layer built on 2026-12-01, so the fixed busybox already in Alpine never reached the images (`--pull` refreshes only the base image) | Proved the layer's age with `docker image history`, then added the `APK_REFRESH` build argument so the layer is rebuilt once per UTC day. The next build installed the fixed busybox and passed the scan gate |
| CPU tables for the load test came back empty or missed the test minute | Wrong time windows: a relative window ("8 minutes ago") started after the test, and `date -u -d '22:10'` read the time as UTC and, without a date, used UTC's "today", which is already tomorrow on a New York evening | Gave every time with its date, time and offset (`2026-12-14 22:10 -0500`) or recorded the start as a Unix timestamp (`date +%s`), and checked the whole converted timestamp, not only the hour |
| siege's summary was missing from the output | Through a pipe, siege's per-request lines and its summary can arrive out of order, so `tail` showed request lines instead | Filtered the summary lines with `grep` on the Jenkins server, which also keeps hundreds of thousands of request lines off the SSH connection |
| The light baseline moved 33.6 MB in one minute; a heavy test would have moved gigabytes | Like a browser, siege reads each page and downloads its 220 KB JavaScript file | Used `--no-parser` for the load test, so 1.6 million requests moved only 274 MB and the load landed on the CPU, which drives scaling |

---

## Phase 8 – Documentation & Submission

**Goal:** make the project easy to run, review and trust: automate the last manual routine, close the gaps found along the way, and prepare the repository to go public.

### Bootstrap script: the session start in one command

Every session starts by rebuilding the stack from code (Phase 3, "Cost control"). That used to be about ten commands typed by hand, and two mistakes were easy to make: forgetting a build argument, and applying images whose scan had found HIGH vulnerabilities (Phase 7). [`scripts/bootstrap.sh`](scripts/bootstrap.sh) runs the whole routine and stops at every failed check:

| Step | What it does |
|---|---|
| Preflight | refuses to run with uncommitted changes, so an image tagged with a commit contains exactly that commit |
| ECR | creates the two repositories (no hourly cost) |
| Build and push | both images from HEAD with the pipeline's flags and both build arguments (`APP_VERSION`, `APK_REFRESH`); existing tags are skipped |
| Scan gate | waits for ECR's scans and **stops on any CRITICAL or HIGH finding, before Terraform creates anything billable** |
| Plan and apply | shows only the `Plan:` line (the full plan contains the account ID) and applies only after I type `yes` |
| Checks | drift check (`No changes`) and a smoke test: `SUCCESS`, the live version equals the commit, `/` returns 200 |

- It never prints the account ID or the ECR registry address; errors are shown with the account ID redacted.
- **First real run (commit `5349f7e`):** 4 ECR resources created; both images built, with the daily package refresh upgrading 8 (backend) and 12 (frontend) packages; scans: backend no findings, frontend 7 MEDIUM; `Plan: 33 to add`, then `33 added`; no drift; the live app answered `SUCCESS` with version `5349f7e`.

![Phase 8 – the bootstrap script: build, scan gate, plan, apply and smoke test in one run](docs/screenshots/phase-08-docs-submission/phase-08-step-1-bootstrap-script.png)

### Docs-only pushes skip the deploy

Until now every push redeployed. Build #48 shows the cost: a README-only commit rebuilt both images entirely from Docker's cache, registered new revisions (`:36` → `:37`) and rolled both services, about 3 min 45 s of work that changed nothing. A new **Change check** stage, right after Checkout, decides whether there is anything to deploy:

1. It asks ECS which commit is **live**: the image tag of each service's running task definition (only the tag is printed; the full image address contains the account ID).
2. It lists the files changed between the live commit and the pushed one (`git diff --name-only <live> HEAD`).
3. If a file under `backend/`, `frontend/` or `jenkins/` changed, the pipeline builds and deploys as before. Otherwise Build, Push, Register and Deploy are skipped, and a **Verify live** stage checks that the app still answers `SUCCESS` with the live version.

| Situation | Decision | Why |
|---|---|---|
| App or pipeline file changed | Deploy | The images or the way they are deployed changed |
| Only docs or screenshots changed | Skip, verify the live app | Nothing that runs has changed |
| `FORCE_DEPLOY` ticked (Build with Parameters) | Deploy | A skipped build also skips the daily package refresh; this rebuilds on demand |
| The two services run different commits | Deploy | A full deploy brings them back in step |
| The live commit is not in Git history | Deploy | Without a comparison, a skip would be a guess |

- **Compared with the live commit, not the previous one:** a push can hold several commits, and a docs commit on top must not hide a code change underneath.
- **Safe default:** whenever the answer is unclear, the pipeline deploys. An unnecessary deploy costs minutes; a wrong skip could leave old code running.
- **First run (build #49, commit `17ef025`):** both services ran `b1eaba9`; the only changed file was `jenkins/Jenkinsfile`, so the stage chose a full deployment: revisions `:37` → `:38`, live version `17ef025`, `Finished: SUCCESS` in about 3 min 24 s.

![Phase 8 – Change check: a pipeline change is detected and deployed](docs/screenshots/phase-08-docs-submission/phase-08-step-2a-change-check-deploy.png)

- **Docs-only test (build #50, commit `a97eaf2`, the commit that added this section):** both services ran `17ef025`; the changed files were `README.md` and a screenshot, so Build, Push, Register and Deploy were skipped. Verify live got `SUCCESS` with version `17ef025`, and the build finished `SUCCESS` about 13 seconds after it started (2026-12-19 12:40:56 → 12:41:09 -0500), compared with about 3 min 45 s for the same kind of change in build #48. No new image, revision or rollout was created.

![Phase 8 – a docs-only push: the deploy stages are skipped and the live app is verified](docs/screenshots/phase-08-docs-submission/phase-08-step-2b-docs-skip.png)

### Jenkins maintenance: disk, plugins and a forced deploy

A CI server is long-lived infrastructure: it collects build leftovers and falls behind on security updates, and it holds deploy permissions, which makes it a target. Routine maintenance, measured before and after:

| Task | Before | After |
|---|---|---|
| Root disk (`df -h /`) | 28 GB, 4.4 GB used (16%) | 4.4 GB used (16%) |
| Docker image tags | 77 | 6 |
| Plugin updates waiting | 21 | none ("No updates available") |

- **Pruning (data older than 24 hours only, so today's build cache stays):** 71 of 77 image tags were removed, but only about 5 MB was freed (960 kB of images, 4.3 MB of build cache). Images built from the same Dockerfiles share almost every layer, so most tags were labels on the same data. `docker system df` even showed a negative "reclaimable" value (-545%) before the prune, because it cannot attribute shared layers. The lesson: judge disk health by bytes on disk (`df -h`), not by image counts. At 16% the disk was healthy.
- **Plugins:** 21 updates, including Git, Credentials, Pipeline and Timestamper, installed with a restart once no build was running. Jenkins came back at 2026-12-19 18:34:13 -0500 (`systemctl show jenkins -p ActiveEnterTimestamp`). If an update had broken something, each plugin's **Downgrade** button is the rollback.
- **Proof after the restart (build #52, commit `e3d8657`):** a manual run with `FORCE_DEPLOY` ticked. The Change check printed `FORCE_DEPLOY is ticked: full build and deployment`, and the pipeline built, scanned, registered `:38` → `:39` and deployed, with live version `e3d8657` and `Finished: SUCCESS` in about 3 min 34 s. One run proved both the updated plugins and the force path of the Change check.

![Phase 8 – Jenkins disk before and after pruning old Docker data](docs/screenshots/phase-08-docs-submission/phase-08-step-3a-disk-prune.png)

![Phase 8 – all plugin updates installed](docs/screenshots/phase-08-docs-submission/phase-08-step-3b-plugins-updated.png)

![Phase 8 – a forced deploy after the plugin updates](docs/screenshots/phase-08-docs-submission/phase-08-step-3c-force-deploy.png)

### Architecture diagram: updated and kept as code

The diagram at the top of this README had drifted from the code: it said `-svc` where the services are called `-service`, `-cpu50` where the scaling policies are called `-cpu-target-tracking`, it showed an Elastic IP that the project decided not to use (Phase 4), and its pipeline listed only five stages. The updated version keeps the same layout and fixes all of that:

- **Real names** from Terraform and the Jenkinsfile, the seven pipeline stages including the Change check, the bootstrap script on the laptop, and "no Elastic IP: stopped between sessions" on Jenkins.
- **Source in Git:** [`docs/architecture/architecture-diagram.svg`](docs/architecture/architecture-diagram.svg) is a plain-text SVG, so an architecture change is a readable diff. The PNG is rendered from it with `rsvg-convert -w 2040 docs/architecture/architecture-diagram.svg -o docs/architecture/architecture-diagram.png`.
- Nothing account-specific is in it: the state bucket is shown as `ecs-fargate-cicd-tfstate-<account-id>`, and no IP addresses or DNS names appear.

### Security audit before going public

When a repository becomes public, every commit in its history becomes public too, not only the current files. So before publishing, the whole history and every screenshot were checked:

| Check | How | Result |
|---|---|---|
| Secrets (access keys, tokens, private keys) in any commit | [gitleaks](https://github.com/gitleaks/gitleaks) in Docker, with `--redact` so a finding can't be printed | 69 commits scanned, **no leaks found** |
| AWS account ID in any file of any commit | `git grep` across `git rev-list --all`; the ID is kept in a shell variable and never printed | **found** in `terraform/backend.hcl.example` since `979f566` (Phase 3); fixed in `6c38456`; current files: 0 |
| Account ID in commit messages | `git log --all --format=%B` | 0 |
| Files that must never be committed (Terraform state, saved plans, `backend.hcl`, SSH keys, `.env`) | `git log --all -- <paths>` | none, ever |
| IP addresses in any text file of any commit | `git grep` with an IPv4 pattern | only `0.0.0.0/0`, `127.0.0.1`, `10.0.0.0/16` and its two subnets |
| Account ID, 12-digit numbers and IP addresses in all 62 screenshots | Tesseract OCR turned every image into text, then the same searches (addresses printed masked) | account ID 0, no 12-digit numbers; the flagged addresses were checked by eye: private task IPs, the diagram's ranges, a Java version (`21.0.13.1`) and an OCR misread of `0.0.0.0/0`. No home or Jenkins IP |

- **The finding:** the example file for the Terraform backend held the real bucket name, which contains the account ID, instead of the `<your-aws-account-id>` placeholder. gitleaks did not flag it because its rules look for credentials, and an account ID is not one; the targeted search did. That is why the audit combines both.
- **Fixed forward, history kept:** AWS documents account IDs as not secret, sensitive or confidential, so there is nothing to revoke. Rewriting the history would change every commit SHA since 2026-12-01, and this README's evidence (image tags, build results, live versions) points to those SHAs. The current files are clean, and the old versions are an accepted, documented risk.
- **Load balancer DNS names** appear in two Phase 3 screenshots. They contain a random ID, not the account ID, and those load balancers no longer exist (the stack is destroyed every session).
- **GitHub token:** Jenkins clones the repository with a read-only, single-repository token (`github-pat`). A public repository can be cloned without one, so the token is removed at the next Jenkins session (job credential set to none, Jenkins credential and GitHub token deleted). Until then it can only read this repository, and it expires by itself after 60 days.

![Phase 8 – gitleaks: no secrets in 69 commits](docs/screenshots/phase-08-docs-submission/phase-08-step-6a-gitleaks.png)

![Phase 8 – history sweep: account ID, forbidden files and IP addresses](docs/screenshots/phase-08-docs-submission/phase-08-step-6b-history-sweep.png)

![Phase 8 – OCR check of all 62 screenshots](docs/screenshots/phase-08-docs-submission/phase-08-step-6c-screenshot-ocr.png)

### Seven MEDIUM findings, one pinned package

Since about 2026-12-10 the scan gate had passed every frontend image with **7 MEDIUM** findings, while this README still described the single MEDIUM accepted in Phase 3. MEDIUM findings don't block deployments by design (only CRITICAL and HIGH do), so they need a human triage before going public:

| Question | Answer |
|---|---|
| What are they? | all 7 in **one package, `nginx 1.30.7-r1`**: the TLS early-data CVE accepted in Phase 3, plus six published since |
| Is there a fix? | yes: `apk version -l "<"` inside the image listed only `nginx-1.30.7-r1 < 1.30.9-r0` (everything else was current) |
| Why didn't the daily package refresh install it? | the official nginx image installs nginx **pinned to an exact version** in Alpine's package list (`/etc/apk/world` contains `nginx=1.30.7-r1` and five pinned `nginx-module-…` lines), and `apk upgrade` never moves a pinned package. The Phase 7 refresh updated busybox, OpenSSL and the rest, but could not touch nginx |
| Fix | raise the base image tag: `FROM nginx:1.30.9-alpine` (commit `04ea88f`, with a comment explaining why `apk upgrade` can't do this job) |
| Result | rebuilt and rescanned with `scripts/bootstrap.sh`: frontend scan `COMPLETE` with **no findings** (`{}`), `nginx version: nginx/1.30.9`, `nginx=1.30.9-r1` |

- **Lesson:** a daily `apk upgrade` covers unpinned packages only. Pinned base-image packages need their own update path: a regular tag bump, ideally automated with Dependabot or Renovate.
- The next pipeline run deploys it automatically: the Change check sees a change under `frontend/`.

![Phase 8 – before: 7 MEDIUM findings, all in nginx 1.30.7](docs/screenshots/phase-08-docs-submission/phase-08-step-4b-medium-findings-before.png)

![Phase 8 – after: nginx 1.30.9, no findings](docs/screenshots/phase-08-docs-submission/phase-08-step-4b-nginx-upgrade.png)

### Going public

The repository was made public on 2026-12-19, after the audit was rerun on the exact state being published: gitleaks scanned 74 commits with no leaks, and no current file contains the account ID.

- **GitHub's own protection is on:** secret scanning with push protection (a push containing a known secret format is rejected) and Dependabot alerts (known vulnerabilities in dependencies, the automated version of the pinned-package lesson above).
- **Public is safe for this pipeline:** Jenkins builds only pushes to `main`, the webhook sends push events only, and only the owner can push to `main`. Forks and pull requests never run code on Jenkins, and the repository contains no credentials.
- **At the next Jenkins session:** the read-only GitHub token is removed (a public repository needs none), and the first pipeline run deploys nginx 1.30.9, because the Change check sees a change under `frontend/`.
- `.gitattributes` tells GitHub's language statistics that `*.tpl` (the IAM policy template) is JSON, not the Smarty template language.

### Problems I solved

| Problem | Cause | Fix |
|---|---|---|
| A README-only push redeployed both services (about 3 min 45 s, new revisions, rolling deployment) | The pipeline built and deployed every push, whatever it changed | A Change check compares the pushed commit with the commit ECS runs and skips Build to Deploy when nothing under `backend/`, `frontend/` or `jenkins/` changed; docs-only pushes now take 11–13 seconds, and `FORCE_DEPLOY` rebuilds on demand |
| The session bootstrap could deploy images with HIGH findings (Phase 7) | About ten manual commands with no scan gate, and easy-to-forget build arguments | `scripts/bootstrap.sh` builds with every argument, stops on CRITICAL or HIGH before anything billable is created, and asks for a typed `yes` |
| Pruning 71 of 77 Docker image tags on Jenkins freed only about 5 MB | Images built from the same Dockerfiles share almost every layer | Judged disk health by bytes on disk (`df -h`, 16%), not image counts, and kept today's build cache |
| The real AWS account ID was in `terraform/backend.hcl.example` since Phase 3 | The real bucket name was typed into the example file instead of the placeholder; gitleaks ignores it because it is not a credential | Found by a targeted history search; placeholder restored; history kept (not a secret per AWS, and rewriting would break the commit SHAs this README cites) |
| 7 MEDIUM findings that the daily package refresh never fixed | The official nginx image pins the nginx package in `/etc/apk/world`, and `apk upgrade` never moves a pinned package | Raised the base image to `nginx:1.30.9-alpine`; the rescan showed no findings |
| The architecture diagram had drifted from the code (`-svc`, `-cpu50`, an Elastic IP never used, five pipeline stages) | A static image doesn't update itself when decisions change | Redrawn with the real names and the Phase 8 additions; the source is a plain-text SVG kept next to the PNG |

---

## Phase 9 – Bonus: GitOps with GitHub Actions

**Goal:** a second, independent CI/CD path. GitHub Actions builds, scans and deploys the same app to the same ECS services on every push to the `gitops` branch, and it reaches AWS through **OIDC** instead of stored credentials: GitHub proves which repository and branch a workflow runs for, and AWS returns temporary credentials that expire after about an hour.

### Design decisions

| Decision | Choice | Why |
|---|---|---|
| Trigger | Push to `gitops` only (no `pull_request` trigger) | `main` stays with Jenkins; forks and pull requests can never run the workflow |
| Default deployer | Jenkins on `main`; GitHub Actions only while testing `gitops` | One deployer at a time. If ECS runs a `gitops` commit, the next Jenkins run sees a different live commit and redeploys `main` (the Phase 8 Change check) |
| AWS access | OIDC role `ecs-fargate-cicd-github-actions-role`, trusted only for `repo:WJDVS@201044941/aws-ecs-fargate-cicd@1476173717:ref:refs/heads/gitops` (GitHub's immutable subject format, see [The real test](#the-real-test)) | No access keys stored in GitHub; another branch or repository cannot assume the role |
| OIDC provider | Created by this project's Terraform | An account can hold only one provider per URL; the preflight showed none existed, so nothing else depends on it |
| Workflow | One self-contained file, `.github/workflows/ecs-fargate-cicd-deploy.yml`, mirroring the Jenkinsfile stages | Easy to compare side by side; the proven Jenkinsfile stays untouched |
| Tooling | Terraform v1.17.2, AWS provider v6.74.0 (unchanged) | No upgrades in the middle of a phase |

![Phase 9 – preflight: no GitHub OIDC provider yet, role name free](docs/screenshots/phase-09-github-actions/phase-09-step-0-oidc-preflight.png)

### OIDC provider and deploy role (Terraform)

[`terraform/github-oidc.tf`](terraform/github-oidc.tf) adds three resources to the stack, so they are built and destroyed with everything else:

| Resource | What it does |
|---|---|
| `aws_iam_openid_connect_provider.github` | Tells AWS to accept identity tokens signed by GitHub Actions (`token.actions.githubusercontent.com`, audience `sts.amazonaws.com`) |
| `aws_iam_role.github_actions` | `ecs-fargate-cicd-github-actions-role`: its trust policy accepts a token only when both claims match exactly |
| `aws_iam_role_policy.github_actions_deploy` | What the role may do once assumed: the same least-privilege set as the Jenkins role |

- **Trust policy:** `sts:AssumeRoleWithWebIdentity` with two `StringEquals` conditions: `aud` = `sts.amazonaws.com` (the token was requested for AWS) and `sub` = `repo:WJDVS/aws-ecs-fargate-cicd:ref:refs/heads/gitops` (this repository, this branch). Many examples use `StringLike` with `repo:owner/repo:*`, which would let any branch, tag or pull request assume the role. **Updated in the real test:** GitHub issues this repository's tokens in the immutable subject format, so the `sub` value is now `repo:WJDVS@201044941/aws-ecs-fargate-cicd@1476173717:ref:refs/heads/gitops`, still matched exactly (see [The real test](#the-real-test)).
- **Permissions:** push to the two ECR repositories and read their scan results, register task definitions, update and describe the two services, pass only the task execution role to ECS, and read load balancers for the smoke test. Every resource is referenced from the stack (`aws_ecr_repository.app`, `aws_ecs_service.app`, `aws_iam_role.task_execution`), so the file never contains the account ID.
- **Temporary credentials only:** the role's maximum session is one hour, and nothing is stored in GitHub.
- **Checked before anything exists:** `terraform validate` passed, and `terraform plan` showed the three new resources on top of the usual 37 (`Plan: 40 to add`).

![Phase 9 – the OIDC provider, role and policy in the Terraform plan](docs/screenshots/phase-09-github-actions/phase-09-step-1-oidc-plan.png)

### The workflow

[`.github/workflows/ecs-fargate-cicd-deploy.yml`](.github/workflows/ecs-fargate-cicd-deploy.yml) runs the same stages as the Jenkinsfile, on GitHub's machines instead of mine:

| GitHub Actions | What it means | Jenkins equivalent here |
|---|---|---|
| Workflow (`on: push: branches: [gitops]`) | One YAML file = one pipeline, started by a push to `gitops` | The job `ecs-fargate-cicd-pipeline`, started by the webhook for pushes to `main` |
| Runner (`ubuntu-24.04`) | A fresh virtual machine for every run, deleted afterwards | The EC2 instance `ecs-fargate-cicd-jenkins`, which I patch and stop |
| Steps and actions | Shell scripts (`run:`) and reusable building blocks (`uses:`) | Stages with `sh` scripts, and plugins |
| Secret `AWS_ACCOUNT_ID` | Encrypted value, masked as `***` in every log | Manual `sed` redaction of the account ID |
| OIDC role | Temporary credentials for each run | The instance role |

| Step | What it does |
|---|---|
| Checkout, image tag | Code without stored Git credentials; the 7-character commit SHA as the image tag |
| AWS credentials through OIDC | `aws-actions/configure-aws-credentials` exchanges GitHub's token for one-hour credentials; `allowed-account-ids` refuses any other AWS account |
| Preflight | Stops unless the identity is `ecs-fargate-cicd-github-actions-role` and both services are `ACTIVE` |
| Build | Same flags and build arguments as Jenkins (`linux/amd64`, `APK_REFRESH`, backend `APP_VERSION`) |
| Push and scan gate | Skips a tag already in ECR; waits for the scan; fails on CRITICAL or HIGH |
| Register, Deploy | Copies the latest task definition with only the image changed, deploys, waits for stability and checks the rollout `COMPLETED` |
| Smoke test | `/api/guid` answers `SUCCESS` with the deployed commit as its version, and `/` returns 200 |

- **Small supply chain:** only two third-party actions (`actions/checkout`, `aws-actions/configure-aws-credentials`); ECR login, push, register and deploy are plain AWS CLI, as in Jenkins.
- **Least privilege on GitHub's side too:** `permissions: id-token: write, contents: read`, no `pull_request` trigger, and a `concurrency` group so two runs never deploy at once.
- **The secret reaches scripts through `env:`,** never pasted into the script text, as GitHub recommends against script injection.
- **Linted before it ever ran:** [actionlint](https://github.com/rhysd/actionlint), which also runs shellcheck on every script, reports no issues.

![Phase 9 – the workflow passes actionlint](docs/screenshots/phase-09-github-actions/phase-09-step-2-actionlint.png)

### Hardening

| Protection | How | Why |
|---|---|---|
| Actions pinned to commit SHAs | `actions/checkout@3d3c42e… # v7.0.1`, `aws-actions/configure-aws-credentials@7896835… # v6.3.3`, both checked with `git ls-remote` | A tag can be moved to different code; a commit SHA can't. On the day of the check, `configure-aws-credentials`' `v6` tag pointed to a different commit than its `v6.3.3` release |
| Pinning enforced by GitHub | Settings → Actions → General: "Require actions to be pinned to a full-length commit SHA" | A later edit that uses a tag (for example a copied `@v4` example) is refused instead of running unreviewed code |
| Read-only default token | "Read repository contents and packages permissions"; the workflow asks only for `id-token: write` and `contents: read` | A compromised step can't push code or change the repository |
| Account ID as a secret | Repository secret `AWS_ACCOUNT_ID`, copied from the AWS CLI straight to the clipboard (`clip.exe`) so it was never shown on screen | GitHub masks it as `***` in the public run logs |

![Phase 9 – the release tags resolved to commit SHAs with git ls-remote](docs/screenshots/phase-09-github-actions/phase-09-step-3-verified-shas.png)

![Phase 9 – Actions settings: SHA pinning required, read-only default token](docs/screenshots/phase-09-github-actions/phase-09-step-3-actions-hardening.png)

### The real test

The first run against real AWS, checked from both sides: a push to `gitops` must deploy, and any other branch must be refused.

![Phase 9 – preflight before the real test: clean repo at ba0a50f, nothing running in AWS](docs/screenshots/phase-09-github-actions/phase-09-step-4a-preflight.png)

**Bootstrap.** `scripts/bootstrap.sh` rebuilt the stack from commit `b4aafa1`. A fresh plan now has **36 resources instead of 33**: the three new ones are the GitHub OIDC provider, the deploy role and its policy. The script's hint line still said 33; it is corrected in step 9.5.

![Phase 9 – bootstrap: 36 resources including the GitHub OIDC provider and deploy role, smoke test SUCCESS](docs/screenshots/phase-09-github-actions/phase-09-step-4b-bootstrap.png)

**Read back from AWS, not taken from Terraform's word.** The OIDC provider exists for `token.actions.githubusercontent.com` with the audience `sts.amazonaws.com`. The role's trust policy allows only `sts:AssumeRoleWithWebIdentity`, and only when the token's `sub` is exactly `repo:WJDVS/aws-ecs-fargate-cicd:ref:refs/heads/gitops` (the old format, changed in the next step); sessions last at most one hour. The permissions policy has the same six statements as the Jenkins role.

![Phase 9 – the OIDC provider and the deploy role's trust conditions, read back from AWS](docs/screenshots/phase-09-github-actions/phase-09-step-4c-oidc-trust.png)

**First deployment by GitHub Actions: failed first, then fixed.** The new `gitops` branch got an empty commit of its own, so the version GitHub Actions deploys is a commit that exists only on `gitops` and is easy to tell apart from anything Jenkins deploys from `main`.

The first run stopped at the credentials step: STS answered *"The web identity token provided could not be validated"*. That error means AWS rejected the token itself, before evaluating the trust policy. CloudTrail showed no record of the attempts, so a temporary step printed the token's claims (never the token itself). The claims revealed two separate causes:

| Evidence in the claims | Cause | Fix |
|---|---|---|
| `sub` was `repo:WJDVS@201044941/aws-ecs-fargate-cicd@1476173717:ref:refs/heads/gitops` | GitHub's immutable subject format for repositories created after 15 July 2026 adds the numeric owner and repository IDs; the trust policy expected the old name-only format | Trust policy `sub` changed to the exact new subject (still `StringEquals`, still only `gitops`), which is also stronger: a re-created repository with the same name gets a new ID and can't match |
| The repository name appeared as `aws-ecs-***` | GitHub masks any log text equal to a secret, so the `AWS_ACCOUNT_ID` secret held the text `fargate-cicd` (also 12 characters), not the account ID | Secret re-saved straight from the AWS CLI to the clipboard; the debug step was then reverted |

![Phase 9 – the first run: the token could not be validated](docs/screenshots/phase-09-github-actions/phase-09-step-4d-oidc-failure.png)

![Phase 9 – the token's claims: new subject format, and part of the repository name masked by the wrong secret](docs/screenshots/phase-09-github-actions/phase-09-step-4d-token-claims.png)

![Phase 9 – the trust policy updated to the immutable subject and read back from AWS](docs/screenshots/phase-09-github-actions/phase-09-step-4d-trust-fix.png)

With both fixes in place, the next push to `gitops` deployed end to end. OIDC gave the run temporary AWS credentials (no stored key), and the workflow built and scanned both images, registered new task definition revisions and deployed them. Its smoke test confirmed that the live version is the `gitops` commit. In the public log, the account ID appears only as `***`.

![Phase 9 – the first successful GitHub Actions run: every step green](docs/screenshots/phase-09-github-actions/phase-09-step-4d-first-run.png)

![Phase 9 – the smoke test step: SUCCESS with the gitops commit as the live version](docs/screenshots/phase-09-github-actions/phase-09-step-4d-smoke-test.png)

**Verified from AWS, not just from the green tick.** Both services run the new task definition revisions with image tag `b2ff65e`, each has a single deployment with rollout `COMPLETED`, and the revisions were registered by `ecs-fargate-cicd-github-actions-role`. AWS's own record shows that GitHub Actions, not Jenkins, made the change. The app answers `SUCCESS` with version `b2ff65e`.

![Phase 9 – AWS side: services on the gitops commit, rollout COMPLETED, registered by the GitHub Actions role](docs/screenshots/phase-09-github-actions/phase-09-step-4e-aws-verify.png)

**Negative test: another branch is refused.** A throwaway branch, `oidc-negative-test`, changed only the workflow's trigger to itself and was pushed. GitHub ran the same workflow, but this time the token's `sub` named `refs/heads/oidc-negative-test`. AWS refused it at the credentials step with `Not authorized to perform sts:AssumeRoleWithWebIdentity`, and no step after it ran. The exact-match trust policy lets in `gitops` and nothing else. The branch was deleted without being merged.

![Phase 9 – negative test: the role refuses a token from another branch](docs/screenshots/phase-09-github-actions/phase-09-step-4f-negative-test.png)

**Hand-back to Jenkins.** Jenkins was started, and a build of `main` (`c3571ed`) was run with **Build with Parameters → FORCE_DEPLOY**. A normal build could have skipped the deploy: since the `gitops` commit, `main` had changed only documentation and Terraform, not the app or the pipeline, and the Change check deploys only for those. Forcing the build made the hand-back deliberate. Jenkins built, scanned, registered and deployed `c3571ed`, and AWS now shows the new revisions registered by `ecs-fargate-cicd-jenkins-role`. Either pipeline can take over cleanly, and only one deploys at a time.

![Phase 9 – Jenkins hand-back: FORCE_DEPLOY build of main, SUCCESS](docs/screenshots/phase-09-github-actions/phase-09-step-4g-jenkins-force-deploy.png)

![Phase 9 – AWS side after the hand-back: main's commit live, registered by the Jenkins role](docs/screenshots/phase-09-github-actions/phase-09-step-4g-handback-aws.png)

**GitHub token removed.** Jenkins had cloned the repository with a read-only, single-repository token (`github-pat`). A public repository needs no credential to clone, so an unused token is only risk. It was removed in three places: the job's repository credential set to *none*, the `github-pat` credential deleted from Jenkins, and the fine-grained token deleted on GitHub. Proof: the next build checked out the repository without any credential, and its Change check skipped the deploy because only documentation had changed.

![Phase 9 – Jenkins checks out the public repository with no credential](docs/screenshots/phase-09-github-actions/phase-09-step-4h-no-token.png)

**Teardown.** The reviewed destroy plan now covers **40 resources**: the usual 37 plus the OIDC provider, the deploy role and its policy. After the apply, Terraform state, load balancers, Elastic IPs and OIDC providers were all 0, and Jenkins was stopped. The OIDC resources are rebuilt by the next bootstrap. Between sessions nothing runs and nothing can assume the role.

![Phase 9 – teardown: state, load balancers, Elastic IPs and OIDC providers all 0, Jenkins stopped](docs/screenshots/phase-09-github-actions/phase-09-step-4i-teardown.png)

### Finishing touches

**Bootstrap hint corrected.** Before asking for `yes`, `scripts/bootstrap.sh` prints the plan line a fresh stack should show. That hint still said 33, a number from before the three OIDC resources were added; it now says **36**. A safety check only helps if the expected value it shows is right.

![Phase 9 – the bootstrap plan hint corrected from 33 to 36](docs/screenshots/phase-09-github-actions/phase-09-step-5a-hint-fix.png)

**Architecture diagram updated.** The [diagram](docs/architecture/architecture-diagram.png) now shows GitHub Actions as a built pipeline instead of a planned bonus. It runs on pushes to `gitops` only, signs in through OIDC with one-hour credentials and no stored keys, and its arrows are solid like Jenkins'. The key adds the design rule: two pipelines, one deployer at a time, and neither stores AWS keys.

![Phase 9 – the updated diagram: GitHub Actions built, OIDC, gitops only](docs/screenshots/phase-09-github-actions/phase-09-step-5b-diagram.png)

**Jenkins vs GitHub Actions, measured.** Both pipelines deploy the same app to the same services. These numbers come from this project's own runs:

| | Jenkins | GitHub Actions |
|---|---|---|
| Trigger | push to `main` (signed webhook) | push to `gitops` |
| Where it runs | my EC2 instance (t3.medium), stopped between sessions | a fresh GitHub-hosted runner for every run |
| AWS identity | EC2 instance role `ecs-fargate-cicd-jenkins-role` | OIDC role `ecs-fargate-cicd-github-actions-role`, credentials for one hour |
| Stored secrets | the webhook HMAC secret only | `AWS_ACCOUNT_ID` only (an identifier, not a credential) |
| Idle cost | ≈ $2.40/month (the stopped disk) | $0 (public repository) |
| Docs-only push | Change check skips the deploy (about 13 seconds) | always builds and deploys |
| Push to live | about 3½ minutes | 3 min 57 s (first green run) |
| Who deployed, according to AWS | `registeredBy` = the Jenkins role (revision 43) | `registeredBy` = the GitHub Actions role (revision 42) |

Jenkins stays the default deployer: it has the Change check and is the pipeline the project was built around. GitHub Actions shows the same delivery with no server to maintain and no AWS keys anywhere, which is how I would start a new project today.

![Phase 9 – the Jenkins vs GitHub Actions comparison in the README](docs/screenshots/phase-09-github-actions/phase-09-step-5c-comparison.png)

### Problems I solved

| Problem | Cause | Fix |
|---|---|---|
| The first GitHub Actions run failed with *"The web identity token provided could not be validated"*, and CloudTrail showed no record of the attempts | GitHub issues tokens for repositories created after 15 July 2026 in an immutable subject format (`repo:OWNER@ID/REPO@ID:ref:…`); the trust policy expected the old name-only format | A temporary step printed the token's claims (never the token); the trust policy now matches the exact new subject, still with `StringEquals` and still for `gitops` only |
| The `AWS_ACCOUNT_ID` secret was wrong even though its length was right | The clipboard held the text `fargate-cicd`, also 12 characters, when the secret was pasted | GitHub's masking gave it away (`aws-ecs-***` in the log); the secret was re-saved straight from the AWS CLI to the clipboard |
| Three README commits had a duplicated block or stray lines | The Markdown was pasted into VS Code by hand as well as applied by the patch | Patches only: apply and stage in one line, then check the md5 of the staged copy (`git show :README.md`) before committing |
| A first `gitops` run could have gone green without deploying anything | A branch pointing at the commit that is already live gives an idempotent run (push, registration and update all skipped) | An empty commit gave `gitops` its own SHA, so the live version proves which pipeline deployed |
| Handing back to Jenkins with a normal build would have skipped the deploy | Since the `gitops` commit, `main` had changed only documentation and Terraform, so the Change check correctly saw nothing to deploy | A `FORCE_DEPLOY` build made the hand-back deliberate; `registeredBy` in AWS confirms which pipeline made each revision |
| Jenkins still held a GitHub token it no longer needed | The token was required while the repository was private; the repository is public now | Removed in three places (job, Jenkins credentials, GitHub); build #55 checked out the code with no credential |
| Wide terminal screenshots were unreadable on GitHub | GitHub scales images to the README width, and long command lines made them up to 1,685 px wide | A small script cropped four of them to their output lines (for example 1685 → 650 px) after checking each file's md5 |
