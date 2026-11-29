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
| 2 | Containerization & Local Testing | ⏳ Next |
| 3 | Infrastructure Provisioning (Terraform) | — |
| 4 | Jenkins Master Setup | — |
| 5 | Create & Push Jenkinsfile | — |
| 6 | Deploy & Validate | — |
| 7 | Load Test & Scaling Validation | — |
| 8 | Documentation & Submission | — |
| 9 | Bonus: GitOps with GitHub Actions | — |

## Repository structure

```text
aws-ecs-fargate-cicd/
├── backend/          # Node.js + Express API (port 8080)
├── frontend/         # React + Vite app (dev server on port 3000)
├── terraform/        # AWS infrastructure as code (Phase 3)
├── loadtest/         # siege load-test commands (Phase 7)
├── docs/
│   ├── architecture/ # architecture diagram
│   └── screenshots/  # evidence for each phase
├── .gitignore        # keeps secrets, state files and build output out of Git
├── .gitattributes    # enforces LF line endings on every machine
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

### Problems I solved

| Symptom | Cause | Fix |
|---|---|---|
| `npm` worked in WSL but `node` was "not found" | WSL adds Windows folders to the Linux `PATH`, so the Windows copy of npm was answering | Installed Node 24 inside Linux with nvm, which puts its own `bin` folder first in `PATH` |
| Blank page, then "Could not reach the backend – Failed to fetch" | The export line in `config.js` was lost while pasting; then the backend process had stopped | Restored the export; tested each link separately (`ss -ltnp`, opening the API URL directly) and restarted the backend in its own terminal |
| Git warned "CRLF will be replaced by LF" | VS Code on Windows saved files with Windows line endings, which break scripts inside Linux containers | Converted files with `dos2unix`, set VS Code to save LF, and added `.gitattributes` so every machine uses LF |

---
