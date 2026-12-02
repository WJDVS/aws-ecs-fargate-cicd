# Project network: one VPC, two public subnets in two Availability Zones,
# an Internet Gateway, and a route table sending internet traffic through it.
# No NAT Gateway (cost decision): tasks get public IPs, and the tasks
# security group only lets the ALB in.

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true # AWS DNS works inside the VPC
  enable_dns_hostnames = true # resources get DNS names (needed by many AWS services)

  tags = {
    Name = "${local.name_prefix}-vpc"
  }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${local.name_prefix}-igw"
  }
}

# One subnet per entry in var.public_subnets ("1a" and "1b").
resource "aws_subnet" "public" {
  for_each = var.public_subnets

  vpc_id            = aws_vpc.main.id
  availability_zone = each.value.az
  cidr_block        = each.value.cidr

  # Nothing gets a public IP automatically; the ECS service asks for public
  # IPs for its tasks explicitly (assign_public_ip = true in Part B).
  map_public_ip_on_launch = false

  tags = {
    Name = "${local.name_prefix}-public-subnet-${each.key}"
    Tier = "public"
  }
}

# Anything not inside the VPC (0.0.0.0/0) goes out through the Internet Gateway.
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "${local.name_prefix}-public-rt"
  }
}

# Attach the public route table to both subnets, which is what makes them "public".
resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}