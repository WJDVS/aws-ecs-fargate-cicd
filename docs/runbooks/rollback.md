# Rollback runbook – aws-ecs-fargate-cicd

**Use when:** a release is live and causing problems that the pipeline's safety nets did not stop (for example, it passes health checks but behaves wrongly). A release that fails its health checks never receives traffic and is rolled back by the ECS deployment circuit breaker on its own.

## 1. Decide

| Situation | Route |
|---|---|
| Users are affected now and the cause is not yet known | **Route A – fast rollback** (minutes, no build), then Route B |
| The cause is known, or nothing is urgent | **Route B – revert or fix in Git** |

## Route A – Fast rollback to a previous revision

Requires the AWS CLI with an IAM identity allowed to update the service, and `jq`. The examples use the backend; for the frontend, replace `backend` with `frontend`.

1. Set the names:
   ```bash
   CLUSTER=ecs-fargate-cicd-cluster; SVC=ecs-fargate-cicd-backend-service; FAMILY=ecs-fargate-cicd-backend
   ```
2. See what is running now:
   ```bash
   aws ecs describe-services --cluster "$CLUSTER" --services "$SVC" --query 'services[0].taskDefinition' --output text | awk -F/ '{print "running:", $2}'
   ```
3. List the candidates (newest first) and the commit each one runs:
   ```bash
   for TD in $(aws ecs list-task-definitions --family-prefix "$FAMILY" --sort DESC --query 'taskDefinitionArns[:3]' --output text); do echo "${TD##*/} -> image tag $(aws ecs describe-task-definition --task-definition "$TD" --query 'taskDefinition.containerDefinitions[0].image' --output text | awk -F: '{print $NF}')"; done
   ```
4. Choose the **last known-good** revision (the image tag is the commit SHA; check it with `git log --oneline`) and roll back to it:
   ```bash
   aws ecs update-service --cluster "$CLUSTER" --service "$SVC" --task-definition "$FAMILY:<revision>" --query 'service.deployments[0].[status,rolloutState]' --output text
   ```
5. Wait, then verify from both sides:
   ```bash
   aws ecs wait services-stable --cluster "$CLUSTER" --services "$SVC" && echo "stable"
   ```
   ```bash
   aws ecs describe-services --cluster "$CLUSTER" --services "$SVC" --query 'services[0].taskDefinition' --output text | awk -F/ '{print "running:", $2}'; curl -s "http://<alb-dns-name>/api/guid" | jq -c
   ```
   Expected: the chosen revision is running, and `/api/guid` returns `SUCCESS` with the chosen commit as `version`.
6. **AWS now differs from `main`.** The next push or pipeline run deploys `main` again, which brings the bad release back. Follow up with Route B straight away.

## Route B – Revert or fix in Git (the normal fix)

```bash
git revert --no-edit <bad-commit-sha>
git push
```

The pipeline builds, scans and deploys the revert like any other commit, and its smoke test confirms that the live backend reports the revert's commit as its version. `git revert` adds a new commit, so the history keeps both the mistake and the fix; never rewrite the history of `main`.

## Return to the state of `main` without a new commit

Jenkins → `ecs-fargate-cicd-pipeline` → **Build Now** re-runs the latest commit on `main`: the push and the registration are skipped (that image and revision already exist), and the Deploy stage points the services back at that commit's revision.

## Always verify

- `/api/guid` returns `SUCCESS` and the expected `version`.
- The service's events end with `has reached a steady state`.
- The load balancer's target group shows the running task as `healthy`.

## Tested

2026-12-13: the backend was rolled back by hand from revision `:21` (commit `aac7f05`) to `:20` (`078b12e`) in about 3 minutes. A loop calling the app every 5 seconds got `HTTP 200` throughout; for a short time the answers alternated between both versions while both tasks were healthy. The next pipeline run (the push of this runbook) then moved the backend from `:20` back to the latest commit of `main`.