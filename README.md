# aws-ecs-fargate-cicd

Git push deploys automatically to auto-scaling AWS ECS Fargate containers.

A two-tier app (React frontend served by nginx, Node.js API backend that returns a GUID) taken from
"runs on my laptop" to "runs on AWS ECS Fargate, deploys itself on every git push through Jenkins,
and scales automatically on CPU load."

![Architecture](docs/architecture/architecture-diagram.png)

## Phases
Documentation for each phase is added as the project progresses.
