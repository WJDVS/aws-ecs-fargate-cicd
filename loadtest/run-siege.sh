#!/usr/bin/env bash
# Run a siege load test against the app's load balancer from the Jenkins server.
#
# Usage (from WSL, with the app stack applied and Jenkins running):
#   loadtest/run-siege.sh baseline       # 5 users, up to 1 s pause each, 60 s (Phase 7 baseline)
#   loadtest/run-siege.sh load           # 50 users, no pause, 12 min (Phase 7 scale-out test)
#   loadtest/run-siege.sh load 2M        # same load profile, shorter run (siege time: 30S, 2M, 1H)
#
# Needs: the AWS CLI signed in, siege installed on the Jenkins server, and the
# SSH key below. The script never prints the server's IP address, the load
# balancer's address or the account ID, so its output is safe for screenshots.

set -euo pipefail

PREFIX="ecs-fargate-cicd"
REGION="us-east-1"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/${PREFIX}-jenkins-key}"
PROFILE="${1:-}"
DURATION="${2:-}"

case "$PROFILE" in
  baseline)
    URL_PATHS=(/ /api/guid)                                  # page and API, 50/50
    SIEGE_ARGS="-c 5 -d 1"                                   # 5 users, random pause up to 1 s
    DURATION="${DURATION:-60S}"
    ;;
  load)
    URL_PATHS=(/api/guid /api/guid /api/guid /api/guid /)    # about 80% API
    SIEGE_ARGS="-b --no-parser -c 50"                        # no pause; skip page assets (keeps transfer small)
    DURATION="${DURATION:-12M}"
    ;;
  *)
    echo "Usage: $0 baseline|load [duration, e.g. 60S, 2M]" >&2
    exit 2
    ;;
esac

if [[ ! "$DURATION" =~ ^[0-9]+[SMH]$ ]]; then
  echo "Invalid duration: $DURATION (use for example 60S, 2M or 1H)" >&2
  exit 2
fi

if [ ! -f "$SSH_KEY" ]; then
  echo "SSH key not found: $SSH_KEY" >&2
  exit 1
fi

# Look up both addresses at run time: both change every session.
JENKINS_IP=$(aws ec2 describe-instances --region "$REGION" \
  --filters "Name=tag:Name,Values=${PREFIX}-jenkins" "Name=instance-state-name,Values=running" \
  --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)
if [ -z "$JENKINS_IP" ] || [ "$JENKINS_IP" = "None" ]; then
  echo "The Jenkins instance is not running. Start it first." >&2
  exit 1
fi

if ! ALB_DNS=$(aws elbv2 describe-load-balancers --region "$REGION" --names "${PREFIX}-alb" \
      --query 'LoadBalancers[0].DNSName' --output text 2>/dev/null); then
  echo "Load balancer ${PREFIX}-alb not found. Is the app stack applied?" >&2
  exit 1
fi

SSH=(ssh -i "$SSH_KEY" -o ServerAliveInterval=30 "ubuntu@${JENKINS_IP}")

# Write the URL file on the Jenkins server: one line per path; repeated paths
# are picked more often, which sets the traffic mix.
for URL_PATH in "${URL_PATHS[@]}"; do
  echo "http://${ALB_DNS}${URL_PATH}"
done | "${SSH[@]}" "cat > ~/siege-urls-${PROFILE}.txt"

echo "Profile:  ${PROFILE} (siege ${SIEGE_ARGS} -t ${DURATION}; paths: ${URL_PATHS[*]})"
echo "Started:  $(date '+%Y-%m-%d %H:%M:%S %Z') (Unix time $(date +%s), for CloudWatch queries)"

# Run siege on the server and send back only its summary: the per-request lines
# stay on the server (hundreds of thousands under load).
"${SSH[@]}" "siege ${SIEGE_ARGS} -t ${DURATION} -i -f ~/siege-urls-${PROFILE}.txt 2>&1 | grep -E '^(Transactions|Availability|Elapsed|Data transferred|Response time|Transaction rate|Throughput|Concurrency|Successful|Failed|Longest|Shortest)'"

echo "Finished: $(date '+%Y-%m-%d %H:%M:%S %Z')"
