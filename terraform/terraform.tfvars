# Values for this environment. Committed to Git: never put secrets here.

aws_region  = "us-east-1"
project     = "ecs-fargate-cicd"
environment = "dev"
owner       = "WJDVS"

vpc_cidr = "10.0.0.0/16"

public_subnets = {
  "1a" = { az = "us-east-1a", cidr = "10.0.1.0/24" }
  "1b" = { az = "us-east-1b", cidr = "10.0.2.0/24" }
}

ecr_repositories = ["frontend", "backend"]
ecr_keep_images  = 10