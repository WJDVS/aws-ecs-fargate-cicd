# GitHub Actions access to AWS through OIDC (Phase 9).
#
# How it works: when a workflow runs, GitHub gives it a short-lived identity
# token signed by GitHub ("workflow in repo X, on branch Y"). The workflow
# hands that token to AWS STS (AssumeRoleWithWebIdentity). AWS checks the
# signature against the OIDC provider below and the conditions in the role's
# trust policy, then returns temporary credentials (about one hour).
# No access keys are stored in GitHub.
#
# The preflight (Phase 9, step 0) showed no GitHub OIDC provider existed in
# the account, so this stack creates it and destroys it with everything else.
# An account can hold only one provider per URL: if another project ever
# needs it, move the provider out of this stack and look it up with a data
# source instead.

locals {
  github_repository    = "WJDVS/aws-ecs-fargate-cicd"
  github_deploy_branch = "gitops"

  # GitHub's immutable subject format (repositories created after
  # 2026-07-15): owner and repository each carry their numeric ID, so a
  # renamed or re-created repository can never match. The IDs are public
  # (GitHub API: .owner.id and .id); confirmed from the token's claims.
  github_owner_id      = "201044941"
  github_repository_id = "1476173717"
  github_subject       = "repo:WJDVS@${local.github_owner_id}/aws-ecs-fargate-cicd@${local.github_repository_id}:ref:refs/heads/${local.github_deploy_branch}"
}

# Trust anchor: "accept identity tokens issued by GitHub Actions".
resource "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"

  # The audience GitHub puts in tokens requested for AWS.
  client_id_list = ["sts.amazonaws.com"]

  # No thumbprint_list: for GitHub's provider, AWS validates the token
  # signature with its own library of trusted certificate authorities.

  tags = {
    Name = "${local.name_prefix}-github-oidc"
  }
}

# Who may assume the role: only workflows from this repository, running for
# a push to the gitops branch. Exact matches (StringEquals), no wildcards.
data "aws_iam_policy_document" "github_actions_assume_role" {
  statement {
    sid     = "AllowGitHubActionsFromGitopsBranchOnly"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [local.github_subject]
    }
  }
}

resource "aws_iam_role" "github_actions" {
  name                 = "${local.name_prefix}-github-actions-role"
  description          = "GitHub Actions (gitops branch only): push images to ECR and deploy the ECS services"
  assume_role_policy   = data.aws_iam_policy_document.github_actions_assume_role.json
  max_session_duration = 3600

  tags = {
    Name = "${local.name_prefix}-github-actions-role"
  }
}

# What the role may do: the same least-privilege set as the Jenkins role
# (jenkins/iam/jenkins-permissions-policy.json.tpl), but every resource is
# referenced from this stack instead of written out with the account ID.
data "aws_iam_policy_document" "github_actions_deploy" {
  statement {
    sid       = "EcrLogin"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"] # this action has no resource-level permissions
  }

  statement {
    sid    = "EcrPushPullAndInspectProjectRepos"
    effect = "Allow"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
      "ecr:DescribeImages",
      "ecr:DescribeImageScanFindings",
    ]
    resources = [for repo in aws_ecr_repository.app : repo.arn]
  }

  statement {
    sid       = "EcsTaskDefinitions"
    effect    = "Allow"
    actions   = ["ecs:RegisterTaskDefinition", "ecs:DescribeTaskDefinition"]
    resources = ["*"] # these actions have no resource-level permissions
  }

  statement {
    sid       = "EcsDeployProjectServices"
    effect    = "Allow"
    actions   = ["ecs:UpdateService", "ecs:DescribeServices"]
    resources = [for service in aws_ecs_service.app : service.id] # a service's ID is its ARN
  }

  statement {
    sid       = "PassOnlyTheTaskExecutionRoleToEcs"
    effect    = "Allow"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.task_execution.arn]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }

  statement {
    sid       = "ReadLoadBalancersForSmokeTest"
    effect    = "Allow"
    actions   = ["elasticloadbalancing:DescribeLoadBalancers"]
    resources = ["*"] # this action has no resource-level permissions
  }
}

resource "aws_iam_role_policy" "github_actions_deploy" {
  name   = "${local.name_prefix}-github-actions-deploy"
  role   = aws_iam_role.github_actions.id
  policy = data.aws_iam_policy_document.github_actions_deploy.json
}

output "github_actions_role_name" {
  description = "IAM role GitHub Actions assumes through OIDC (gitops branch only)"
  value       = aws_iam_role.github_actions.name
}

output "github_actions_role_arn" {
  description = "ARN of that role, needed by the workflow. Contains the account ID: don't screenshot it uncropped."
  value       = aws_iam_role.github_actions.arn
}
