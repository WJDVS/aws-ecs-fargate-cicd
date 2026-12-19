#!/usr/bin/env bash
# Rebuild the app stack from code at the start of a session (decision 8).
#
# Usage (from the repository root, in WSL, signed in to the AWS CLI):
#   scripts/bootstrap.sh
#
# Steps: ECR repositories -> build both images from HEAD -> push -> wait for the
# ECR scans and STOP on any CRITICAL or HIGH finding -> terraform plan -> apply
# after you type "yes" -> check for drift -> smoke test through the load balancer.
# Same build flags as the Jenkins pipeline. Never prints the account ID or the
# ECR registry address, so its output is safe for screenshots.

set -euo pipefail

PREFIX="ecs-fargate-cicd"
REGION="us-east-1"
TF=(terraform -chdir=terraform)

LOG=$(mktemp)
REGISTRY=""
cleanup() {
  if [ -n "$REGISTRY" ]; then docker logout "$REGISTRY" >/dev/null 2>&1 || true; fi
  rm -f "$LOG"
}
trap cleanup EXIT

step() { echo; echo "== $* =="; }

# Run a command quietly; on failure show its output with the account ID
# replaced, then stop.
run_quiet() {
  if ! "$@" >"$LOG" 2>&1; then
    echo "FAILED: $*" | sed "s/${ACCOUNT_ID:-ACCOUNT_ID_NOT_SET}/<account-id>/g"
    sed "s/${ACCOUNT_ID:-ACCOUNT_ID_NOT_SET}/<account-id>/g" "$LOG"
    exit 1
  fi
}

step "Preflight"
if [ ! -f terraform/providers.tf ] || [ ! -f backend/Dockerfile ]; then
  echo "Run this from the repository root (aws-ecs-fargate-cicd)." >&2
  exit 1
fi
if [ -n "$(git status --porcelain)" ]; then
  echo "The working tree has uncommitted changes. Commit or stash them first:" >&2
  echo "the images must contain exactly the commit they are tagged with." >&2
  git status --short >&2
  exit 1
fi
GIT_SHA=$(git rev-parse --short=7 HEAD)
APK_REFRESH=$(date -u +%Y-%m-%d)
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGISTRY_ADDR="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com"
echo "Commit:        $GIT_SHA ($(git log -1 --pretty=%s))"
echo "Package date:  $APK_REFRESH (APK_REFRESH, UTC)"
echo "AWS identity:  $(aws sts get-caller-identity --query Arn --output text | awk -F/ '{print $NF}')"

step "1. ECR repositories (targeted apply)"
run_quiet "${TF[@]}" apply -auto-approve -input=false \
  -target='aws_ecr_repository.app' -target='aws_ecr_lifecycle_policy.app' \
  -var="image_tag=${GIT_SHA}"
grep -E '^Apply complete!' "$LOG" || true

step "2. Build both images (linux/amd64, no attestations)"
for APP in backend frontend; do
  ARGS=(--build-arg "APK_REFRESH=${APK_REFRESH}")
  if [ "$APP" = "backend" ]; then
    ARGS+=(--build-arg "APP_VERSION=${GIT_SHA}")
  fi
  echo "building ${PREFIX}-${APP}:${GIT_SHA} ..."
  run_quiet docker build --pull --platform linux/amd64 --provenance=false --sbom=false \
    --progress=plain --label "org.opencontainers.image.revision=$(git rev-parse HEAD)" \
    "${ARGS[@]}" -t "${PREFIX}-${APP}:${GIT_SHA}" "./${APP}"
  # Show whether the package-refresh layer ran today or came from the cache
  if grep -q "Alpine package refresh: ${APK_REFRESH}$" "$LOG"; then
    echo "  apk upgrade ran: $(grep -c ' Upgrading ' "$LOG" || true) package(s) upgraded"
  else
    echo "  apk upgrade layer reused from today's cache"
  fi
  echo "  built ${PREFIX}-${APP}:${GIT_SHA}"
done

step "3. Push to ECR (existing tags are skipped: tags are immutable)"
REGISTRY="$REGISTRY_ADDR"
run_quiet sh -c 'aws ecr get-login-password --region "$1" | docker login --username AWS --password-stdin "$2"' sh "$REGION" "$REGISTRY"
echo "logged in to ECR (registry address not printed)"
for APP in backend frontend; do
  REPO="${PREFIX}-${APP}"
  if aws ecr describe-images --repository-name "$REPO" --image-ids imageTag="$GIT_SHA" >/dev/null 2>&1; then
    echo "$REPO:$GIT_SHA already in ECR: push skipped"
  else
    run_quiet docker tag "$REPO:$GIT_SHA" "$REGISTRY/$REPO:$GIT_SHA"
    run_quiet docker push "$REGISTRY/$REPO:$GIT_SHA"
    echo "$REPO:$GIT_SHA pushed"
  fi
done

step "4. Scan gate (stop on CRITICAL or HIGH)"
BLOCKED=0
for APP in backend frontend; do
  REPO="${PREFIX}-${APP}"
  STATUS=NONE
  for _ in $(seq 1 30); do
    STATUS=$(aws ecr describe-image-scan-findings --repository-name "$REPO" --image-id imageTag="$GIT_SHA" \
      --query 'imageScanStatus.status' --output text 2>/dev/null || echo NONE)
    [ "$STATUS" = "COMPLETE" ] && break
    if [ "$STATUS" = "FAILED" ] || [ "$STATUS" = "UNSUPPORTED_IMAGE" ]; then break; fi
    sleep 10
  done
  if [ "$STATUS" != "COMPLETE" ]; then
    echo "$REPO:$GIT_SHA scan did not complete (status: $STATUS)"
    BLOCKED=1
    continue
  fi
  COUNTS=$(aws ecr describe-image-scan-findings --repository-name "$REPO" --image-id imageTag="$GIT_SHA" \
    --query 'imageScanFindings.findingSeverityCounts' --output json)
  COUNTS=${COUNTS:-null}
  CRITICAL=$(echo "$COUNTS" | jq '.CRITICAL // 0')
  HIGH=$(echo "$COUNTS" | jq '.HIGH // 0')
  echo "$REPO:$GIT_SHA findings: $(echo "$COUNTS" | jq -c '. // {}')"
  if [ "$CRITICAL" -gt 0 ] || [ "$HIGH" -gt 0 ]; then
    BLOCKED=1
  fi
done
if [ "$BLOCKED" -ne 0 ]; then
  echo
  echo "STOPPED: critical/high findings (or no scan result). Nothing beyond ECR was created."
  echo "Triage the findings, fix and commit, then run this script again."
  exit 1
fi
echo "scan gate passed: no critical or high findings"

step "5. Terraform plan (image_tag=${GIT_SHA})"
run_quiet "${TF[@]}" plan -input=false -no-color -var="image_tag=${GIT_SHA}" -out=tfplan
PLAN_LINE=$(grep -E '^Plan:|^No changes' "$LOG" || true)
echo "${PLAN_LINE:-no plan summary found}"
echo "(a fresh stack is: Plan: 33 to add, 0 to change, 0 to destroy.)"

read -r -p "Apply this plan? Type yes to continue: " ANSWER
if [ "$ANSWER" != "yes" ]; then
  rm -f terraform/tfplan
  echo "Not applied. The ECR repositories and images remain (no hourly cost)."
  exit 0
fi

step "6. Apply (waits until both services are healthy, about 5-8 minutes)"
run_quiet "${TF[@]}" apply -input=false -no-color tfplan
grep -E '^Apply complete!' "$LOG" || true
rm -f terraform/tfplan

step "7. Drift check"
set +e
"${TF[@]}" plan -input=false -no-color -detailed-exitcode -var="image_tag=${GIT_SHA}" >"$LOG" 2>&1
DRIFT=$?
set -e
case "$DRIFT" in
  0) echo "No changes: the infrastructure matches the code" ;;
  2) echo "WARNING: the plan still shows changes"; grep -E '^Plan:' "$LOG" || true ;;
  *) echo "FAILED: drift check"; sed "s/${ACCOUNT_ID}/<account-id>/g" "$LOG"; exit 1 ;;
esac

step "8. Smoke test through the load balancer"
APP_URL="http://$("${TF[@]}" output -raw alb_dns_name)"
BODY=""
for _ in $(seq 1 6); do
  BODY=$(curl -fsS --max-time 5 "$APP_URL/api/guid" 2>/dev/null) && break
  BODY=""
  sleep 5
done
if [ -z "$BODY" ]; then
  echo "Smoke test FAILED: no answer from /api/guid"
  exit 1
fi
MESSAGE=$(echo "$BODY" | jq -r '.message // "none"')
VERSION=$(echo "$BODY" | jq -r '.version // "none"')
CODE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$APP_URL/" || true)
echo "GET /api/guid -> message $MESSAGE, version $VERSION (expected $GIT_SHA)"
echo "GET / -> HTTP $CODE"
if [ "$MESSAGE" != "SUCCESS" ] || [ "$VERSION" != "$GIT_SHA" ] || [ "$CODE" != "200" ]; then
  echo "Smoke test FAILED"
  exit 1
fi
echo
echo "Bootstrap complete: ${GIT_SHA} is live. Next: Jenkins Build Now (the pipeline then owns deployments)."
