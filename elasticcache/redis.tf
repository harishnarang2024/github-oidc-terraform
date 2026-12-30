
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "ap-south-1"
}

# -------------------------
# Variables
# -------------------------

variable "auth_token" {
  description = "Redis AUTH token (16-128 characters)"
  type        = string
  sensitive   = true

  validation {
    condition     = length(var.auth_token) >= 16 && length(var.auth_token) <= 128
    error_message = "AUTH token must be between 16 and 128 characters."
  }
}

# -------------------------
# Availability Zones
# -------------------------

data "aws_availability_zones" "available" {
  state = "available"
}

# -------------------------
# Ubuntu AMI
# -------------------------

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# -------------------------
# VPC
# -------------------------

resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "redis-vpc"
  }
}

# -------------------------
# Internet Gateway
# -------------------------

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "redis-igw"
  }
}

# -------------------------
# Subnets
# -------------------------

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true

  tags = {
    Name = "redis-public-subnet"
  }
}

resource "aws_subnet" "private_a" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.2.0/24"
  availability_zone = data.aws_availability_zones.available.names[0]

  tags = {
    Name = "redis-private-subnet-a"
  }
}

resource "aws_subnet" "private_b" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.3.0/24"
  availability_zone = data.aws_availability_zones.available.names[1]

  tags = {
    Name = "redis-private-subnet-b"
  }
}

# -------------------------
# Public Route Table
# -------------------------

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "redis-public-rt"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# -------------------------
# NAT Gateway
# -------------------------

resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "redis-nat-eip"
  }
}

resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public.id

  depends_on = [aws_internet_gateway.main]

  tags = {
    Name = "redis-nat"
  }
}

# -------------------------
# Private Route Table
# -------------------------

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.main.id
  }

  tags = {
    Name = "redis-private-rt"
  }
}

resource "aws_route_table_association" "private_a" {
  subnet_id      = aws_subnet.private_a.id
  route_table_id = aws_route_table.private.id
}

resource "aws_route_table_association" "private_b" {
  subnet_id      = aws_subnet.private_b.id
  route_table_id = aws_route_table.private.id
}

# -------------------------
# EC2 Security Group
# -------------------------

resource "aws_security_group" "ec2" {
  name        = "redis-ec2-sg"
  description = "Private EC2 client"
  vpc_id      = aws_vpc.main.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "redis-ec2-sg"
  }
}

# -------------------------
# Redis Security Group
# -------------------------

resource "aws_security_group" "redis" {
  name        = "redis-cache-sg"
  description = "Allow Redis from EC2 only"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "Redis from EC2"
    from_port       = 6379
    to_port         = 6379
    protocol        = "tcp"
    security_groups = [aws_security_group.ec2.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "redis-cache-sg"
  }
}

# -------------------------
# ElastiCache Subnet Group
# -------------------------

resource "aws_elasticache_subnet_group" "main" {
  name        = "redis-private-subnet-group"
  description = "Private subnets for Redis"

  subnet_ids = [
    aws_subnet.private_a.id,
    aws_subnet.private_b.id
  ]

  tags = {
    Name = "redis-subnet-group"
  }
}

# -------------------------
# Redis OSS Replication Group
# One node, zero replicas
# Cluster mode disabled
# AUTH token enabled
# -------------------------

resource "aws_elasticache_replication_group" "redis" {
  replication_group_id = "redis-oss-single"
  description          = "Redis OSS single node with AUTH token"

  engine         = "redis"
  engine_version = "7.0"
  node_type      = "cache.t3.micro"
  port           = 6379

  parameter_group_name = "default.redis7"

  cluster_mode       = "disabled"
  num_cache_clusters = 1

  automatic_failover_enabled = false
  multi_az_enabled           = false

  subnet_group_name  = aws_elasticache_subnet_group.main.name
  security_group_ids = [aws_security_group.redis.id]

  transit_encryption_enabled = true
  at_rest_encryption_enabled = true

  auth_token = var.auth_token

  apply_immediately = true

  tags = {
    Name = "redis-oss-single"
  }
}

# -------------------------
# IAM Role for EC2 SSM
# -------------------------

resource "aws_iam_role" "ec2" {
  name = "redis-ec2-ssm-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "ec2.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2" {
  name = "redis-ec2-instance-profile"
  role = aws_iam_role.ec2.name
}

# -------------------------
# Private EC2 Redis Client
# -------------------------

resource "aws_instance" "redis_client" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.private_a.id
  vpc_security_group_ids = [aws_security_group.ec2.id]

  iam_instance_profile = aws_iam_instance_profile.ec2.name

  associate_public_ip_address = false

  root_block_device {
    volume_type = "gp3"
    volume_size = 8
  }

  user_data = <<-EOF
    #!/bin/bash
    set -eux

    apt-get update -y
    apt-get install -y redis-tools
  EOF

  depends_on = [
    aws_route_table_association.private_a,
    aws_nat_gateway.main,
    aws_iam_role_policy_attachment.ssm
  ]

  tags = {
    Name = "redis-client-ec2"
  }
}

# -------------------------
# Outputs
# -------------------------

output "redis_replication_group_id" {
  value = aws_elasticache_replication_group.redis.id
}

output "redis_member_clusters" {
  value = aws_elasticache_replication_group.redis.member_clusters
}

output "redis_reader_endpoint" {
  value = aws_elasticache_replication_group.redis.reader_endpoint_address
}

output "redis_primary_endpoint" {
  value = aws_elasticache_replication_group.redis.primary_endpoint_address
}

output "redis_cluster_mode" {
  value = aws_elasticache_replication_group.redis.cluster_mode
}

output "redis_node_count" {
  value = aws_elasticache_replication_group.redis.num_cache_clusters
}

output "ec2_instance_id" {
  value = aws_instance.redis_client.id
}

output "ec2_private_ip" {
  value = aws_instance.redis_client.private_ip
}

terraform.tfvars
auth_token = "Redis#Auth2026!Secure"
####################################################


terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "ap-south-1"
}

# -------------------------
# Redis AUTH token
# Keep token in this one place
# -------------------------

locals {
  auth_token = "Redis#Auth2026!Secure"
}

# -------------------------
# Availability Zones
# -------------------------

data "aws_availability_zones" "available" {
  state = "available"
}

# -------------------------
# Ubuntu AMI
# -------------------------

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# -------------------------
# VPC
# -------------------------

resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "redis-vpc"
  }
}

# -------------------------
# Internet Gateway
# -------------------------

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "redis-igw"
  }
}

# -------------------------
# Subnets
# -------------------------

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true

  tags = {
    Name = "redis-public-subnet"
  }
}

resource "aws_subnet" "private_a" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.2.0/24"
  availability_zone = data.aws_availability_zones.available.names[0]

  tags = {
    Name = "redis-private-subnet-a"
  }
}

resource "aws_subnet" "private_b" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.3.0/24"
  availability_zone = data.aws_availability_zones.available.names[1]

  tags = {
    Name = "redis-private-subnet-b"
  }
}

# -------------------------
# Public Route Table
# -------------------------

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "redis-public-rt"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# -------------------------
# NAT Gateway
# -------------------------

resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "redis-nat-eip"
  }
}

resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public.id

  depends_on = [aws_internet_gateway.main]

  tags = {
    Name = "redis-nat"
  }
}

# -------------------------
# Private Route Table
# -------------------------

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.main.id
  }

  tags = {
    Name = "redis-private-rt"
  }
}

resource "aws_route_table_association" "private_a" {
  subnet_id      = aws_subnet.private_a.id
  route_table_id = aws_route_table.private.id
}

resource "aws_route_table_association" "private_b" {
  subnet_id      = aws_subnet.private_b.id
  route_table_id = aws_route_table.private.id
}

# -------------------------
# EC2 Security Group
# -------------------------

resource "aws_security_group" "ec2" {
  name        = "redis-ec2-sg"
  description = "Private EC2 Redis client"
  vpc_id      = aws_vpc.main.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "redis-ec2-sg"
  }
}

# -------------------------
# Redis Security Group
# -------------------------

resource "aws_security_group" "redis" {
  name        = "redis-cache-sg"
  description = "Allow Redis from EC2 only"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "Redis from EC2"
    from_port       = 6379
    to_port         = 6379
    protocol        = "tcp"
    security_groups = [aws_security_group.ec2.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "redis-cache-sg"
  }
}

# -------------------------
# ElastiCache Subnet Group
# -------------------------

resource "aws_elasticache_subnet_group" "main" {
  name        = "redis-private-subnet-group"
  description = "Private subnets for Redis"

  subnet_ids = [
    aws_subnet.private_a.id,
    aws_subnet.private_b.id
  ]

  tags = {
    Name = "redis-subnet-group"
  }
}

# -------------------------
# Redis OSS Replication Group
# One primary, zero replicas
# Cluster mode disabled
# AUTH token enabled
# -------------------------

resource "aws_elasticache_replication_group" "redis" {
  replication_group_id = "redis-oss-single"
  description          = "Redis OSS single node with AUTH"

  engine         = "redis"
  engine_version = "7.0"
  node_type      = "cache.t3.micro"
  port           = 6379

  parameter_group_name = "default.redis7"

  cluster_mode       = "disabled"
  num_cache_clusters = 1

  automatic_failover_enabled = false
  multi_az_enabled           = false

  subnet_group_name  = aws_elasticache_subnet_group.main.name
  security_group_ids = [aws_security_group.redis.id]

  transit_encryption_enabled = true
  at_rest_encryption_enabled = true

  auth_token = local.auth_token

  apply_immediately = true

  tags = {
    Name = "redis-oss-single"
  }
}

# -------------------------
# IAM Role for EC2 SSM
# -------------------------

resource "aws_iam_role" "ec2" {
  name = "redis-ec2-ssm-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "ec2.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2" {
  name = "redis-ec2-instance-profile"
  role = aws_iam_role.ec2.name
}

# -------------------------
# Private EC2 Redis Client
# -------------------------

resource "aws_instance" "redis_client" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.private_a.id
  vpc_security_group_ids = [aws_security_group.ec2.id]

  iam_instance_profile = aws_iam_instance_profile.ec2.name

  associate_public_ip_address = false

  root_block_device {
    volume_type = "gp3"
    volume_size = 8
  }

  user_data = <<-EOF
    #!/bin/bash
    set -eux

    apt-get update -y
    apt-get install -y redis-tools
  EOF

  depends_on = [
    aws_route_table_association.private_a,
    aws_nat_gateway.main,
    aws_iam_role_policy_attachment.ssm
  ]

  tags = {
    Name = "redis-client-ec2"
  }
}

# -------------------------
# Outputs
# -------------------------

output "redis_replication_group_id" {
  value = aws_elasticache_replication_group.redis.id
}

output "redis_primary_endpoint" {
  value = aws_elasticache_replication_group.redis.primary_endpoint_address
}

output "redis_reader_endpoint" {
  value = aws_elasticache_replication_group.redis.reader_endpoint_address
}

output "redis_cluster_mode" {
  value = aws_elasticache_replication_group.redis.cluster_mode
}

output "redis_node_count" {
  value = aws_elasticache_replication_group.redis.num_cache_clusters
}

output "redis_member_clusters" {
  value = aws_elasticache_replication_group.redis.member_clusters
}

output "ec2_instance_id" {
  value = aws_instance.redis_client.id
}

output "ec2_private_ip" {
  value = aws_instance.redis_client.private_ip
}

output "ssm_connect_command" {
  value = "aws ssm start-session --target ${aws_instance.redis_client.id} --region ap-south-1"
}

output "ssm_connect_command" {
  value = "aws ssm start-session --target ${aws_instance.redis_client.id} --region ap-south-1"
}
