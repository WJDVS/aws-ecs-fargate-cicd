# aws-ecs-fargate-cicd

**Git push deploys automatically to auto-scaling AWS ECS Fargate containers.**

This project takes a two-tier web app (a React frontend served by nginx and a Node.js API backend that returns a GUID) from "runs on my laptop" to "runs on AWS ECS Fargate, deploys itself on every git push through Jenkins, and scales automatically on CPU load."

When the frontend reaches the backend, the page shows **SUCCESS** plus a GUID. That same check proves every phase works, from my laptop to the cloud.

## Architecture

> **Status:** this is the target architecture. It is being built phase by phase; see [Phases](#phases) for what is complete.

![Architecture](docs/architecture/architecture-diagram.png)

- **App:** React frontend (nginx, port 80) and Node.js API (port 8080) running as ECS Fargate services behind one Application Load Balancer (`/` → frontend, `/api/*` → backend).
- **Infrastructure as Code:** Terraform builds the VPC, load balancer, ECS cluster and services, ECR repositories, IAM roles, CloudWatch logs and Auto Scaling.
- **CI/CD:** Jenkins on EC2 builds Docker images on every push, tags them with the Git commit SHA, pushes them to ECR and deploys them to ECS.
- **Scaling:** each service scales from 1 to 4 tasks when average CPU passes 50%.

## Phases

Each phase builds on the one before it. Documentation is added as the project progresses.

| Phase | Title | Status |
|---|---|---|
| 1 | Local Setup & Application Validation | ✅ Complete |
| 2 | Containerization & Local Testing | ✅ Complete |
| 3 | Infrastructure Provisioning (Terraform) | ⏳ Next |
| 4 | Jenkins Master Setup | — |
| 5 | Create & Push Jenkinsfile | — |
| 6 | Deploy & Validate | — |
| 7 | Load Test & Scaling Validation | — |
| 8 | Documentation & Submission | — |
| 9 | Bonus: GitOps with GitHub Actions | — |

## Repository structure

```text
aws-ecs-fargate-cicd/
├── backend/              # Node.js + Express API (port 8080) + Dockerfile
├── frontend/             # React + Vite app, multi-stage Dockerfile, nginx config
├── terraform/            # AWS infrastructure as code (Phase 3)
├── loadtest/             # siege load-test commands (Phase 7)
├── docs/
│   ├── architecture/     # architecture diagram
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
curl -s -i -H "Origin: http://localhost:3000" \
  http://localhost:8080/api/guid | grep -i access-control    # CORS header allows the frontend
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
| `ecs-fargate-cicd-frontend` | `node:24.22.3-alpine` → `nginx:1.30.7-alpine` | 80 | Multi-stage build (only `dist/` is shipped), SPA fallback, immutable caching for hashed assets, `no-cache` for `index.html` |

Base images are pinned to exact versions so every build (laptop, Jenkins, GitHub Actions) starts from the same foundation.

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

Browser DevTools confirm the page calls `http://localhost:3000/api/guid` (same origin, no CORS). The response headers `Server: nginx` and `X-Powered-By: Express` show the request passed through nginx and was answered by the backend:

![Phase 2 – same-origin API call in DevTools](docs/screenshots/phase-02-docker/phase-02-step-7-devtools-same-origin.png)

### Problems I solved

| Symptom | Cause | Fix |
|---|---|---|
| `docker build` failed: `open Dockerfile: no such file or directory` | The frontend Dockerfile and `nginx.conf` were created with a relative path (`code frontend/Dockerfile`) while inside `backend/`, so they landed in `backend/frontend/` | Found them with `find`, moved them with absolute paths (`mv`), removed the stray folder with `rmdir`, and now create files from the repo root |

---

> **Since Phase 3:** the unused CORS middleware was removed and the `X-Powered-By` header disabled, because every environment now calls the API on the same origin. The Phase 1 screenshots show the earlier behaviour.