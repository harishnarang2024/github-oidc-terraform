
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

# --------------------------------------------------
# DATA SOURCES
# --------------------------------------------------

data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

# --------------------------------------------------
# VPC
# --------------------------------------------------

resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "rds-iam-vpc"
  }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "rds-iam-igw"
  }
}

# --------------------------------------------------
# SUBNETS
# --------------------------------------------------

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true

  tags = {
    Name = "rds-iam-public"
  }
}

resource "aws_subnet" "private_a" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.2.0/24"
  availability_zone = data.aws_availability_zones.available.names[0]

  tags = {
    Name = "rds-iam-private-a"
  }
}

resource "aws_subnet" "private_b" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.3.0/24"
  availability_zone = data.aws_availability_zones.available.names[1]

  tags = {
    Name = "rds-iam-private-b"
  }
}

# --------------------------------------------------
# PUBLIC ROUTE TABLE
# --------------------------------------------------

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "rds-iam-public-rt"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# --------------------------------------------------
# NAT GATEWAY
# --------------------------------------------------

resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "rds-iam-nat-eip"
  }
}

resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public.id

  depends_on = [aws_internet_gateway.main]

  tags = {
    Name = "rds-iam-nat"
  }
}

# --------------------------------------------------
# PRIVATE ROUTE TABLE
# --------------------------------------------------

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.main.id
  }

  tags = {
    Name = "rds-iam-private-rt"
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

# --------------------------------------------------
# SECURITY GROUPS
# --------------------------------------------------

resource "aws_security_group" "ec2" {
  name        = "rds-iam-ec2-sg"
  description = "Private EC2 security group"
  vpc_id      = aws_vpc.main.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "rds-iam-ec2-sg"
  }
}

resource "aws_security_group" "rds" {
  name        = "rds-iam-db-sg"
  description = "Allow MySQL from EC2 only"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "MySQL from EC2"
    from_port       = 3306
    to_port         = 3306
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
    Name = "rds-iam-db-sg"
  }
}

# --------------------------------------------------
# RDS SUBNET GROUP
# --------------------------------------------------

resource "aws_db_subnet_group" "main" {
  name = "rds-iam-subnet-group"

  subnet_ids = [
    aws_subnet.private_a.id,
    aws_subnet.private_b.id
  ]

  tags = {
    Name = "rds-iam-subnet-group"
  }
}

# --------------------------------------------------
# RDS MYSQL
# --------------------------------------------------

resource "aws_db_instance" "main" {
  identifier = "rds-iam-mysql"

  engine         = "mysql"
  instance_class = "db.t3.micro"

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true

  db_name  = "appdb"
  username = "dbadmin"

  # AWS manages the master password in Secrets Manager.
  # No master password in Terraform code or tfvars.
  manage_master_user_password = true

  port = 3306

  # Enable IAM database authentication.
  iam_database_authentication_enabled = true

  db_subnet_group_name = aws_db_subnet_group.main.name

  vpc_security_group_ids = [
    aws_security_group.rds.id
  ]

  publicly_accessible = false

  multi_az = false

  backup_retention_period = 0

  auto_minor_version_upgrade = true

  deletion_protection = false
  skip_final_snapshot  = true

  apply_immediately = true

  tags = {
    Name = "rds-iam-mysql"
  }
}

# --------------------------------------------------
# IAM ROLE FOR EC2
# --------------------------------------------------

resource "aws_iam_role" "ec2" {
  name = "rds-iam-ec2-role"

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

# --------------------------------------------------
# SSM PERMISSION
# --------------------------------------------------

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# --------------------------------------------------
# IAM DATABASE AUTHENTICATION PERMISSION
# --------------------------------------------------

resource "aws_iam_role_policy" "rds_connect" {
  name = "rds-iam-connect-policy"
  role = aws_iam_role.ec2.id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Action = [
          "rds-db:connect"
        ]

        Resource = [
          "arn:aws:rds-db:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:dbuser:${aws_db_instance.main.resource_id}/iam_db_user"
        ]
      },
      {
        Effect = "Allow"

        Action = [
          "secretsmanager:GetSecretValue"
        ]

        Resource = [
          aws_db_instance.main.master_user_secret[0].secret_arn
        ]
      }
    ]
  })
}

# --------------------------------------------------
# EC2 INSTANCE PROFILE
# --------------------------------------------------

resource "aws_iam_instance_profile" "ec2" {
  name = "rds-iam-ec2-profile"
  role = aws_iam_role.ec2.name
}

# --------------------------------------------------
# PRIVATE EC2
# --------------------------------------------------

resource "aws_instance" "client" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t2.micro"
  subnet_id              = aws_subnet.private_a.id
  vpc_security_group_ids = [aws_security_group.ec2.id]

  associate_public_ip_address = false

  iam_instance_profile = aws_iam_instance_profile.ec2.name

  root_block_device {
    volume_size = 8
    volume_type = "gp3"
  }

  user_data = <<-EOF
    #!/bin/bash
    set -e

    export DEBIAN_FRONTEND=noninteractive

    apt-get update
    apt-get install -y mysql-client awscli jq curl

    # Download AWS RDS CA bundle.
    curl -fsSL \
      https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem \
      -o /home/ubuntu/global-bundle.pem

    chown ubuntu:ubuntu /home/ubuntu/global-bundle.pem
    chmod 644 /home/ubuntu/global-bundle.pem

    # RDS details.
    RDS_HOST="${aws_db_instance.main.address}"
    RDS_PORT="3306"
    DB_NAME="appdb"
    MASTER_SECRET_ARN="${aws_db_instance.main.master_user_secret[0].secret_arn}"

    export AWS_DEFAULT_REGION="${data.aws_region.current.name}"

    # Retrieve RDS-managed master credentials.
    MASTER_JSON=$(aws secretsmanager get-secret-value \
      --secret-id "$MASTER_SECRET_ARN" \
      --query SecretString \
      --output text)

    MASTER_USERNAME=$(echo "$MASTER_JSON" | jq -r '.username')
    MASTER_PASSWORD=$(echo "$MASTER_JSON" | jq -r '.password')

    # Wait until RDS is accepting connections.
    for i in $(seq 1 40); do
      if MYSQL_PWD="$MASTER_PASSWORD" mysql \
        --host="$RDS_HOST" \
        --port="$RDS_PORT" \
        --user="$MASTER_USERNAME" \
        --ssl-ca=/home/ubuntu/global-bundle.pem \
        --ssl-mode=VERIFY_IDENTITY \
        -e "SELECT 1;" >/dev/null 2>&1; then
        break
      fi

      sleep 30
    done

    # Create IAM-authenticated MySQL user.
    MYSQL_PWD="$MASTER_PASSWORD" mysql \
      --host="$RDS_HOST" \
      --port="$RDS_PORT" \
      --user="$MASTER_USERNAME" \
      --ssl-ca=/home/ubuntu/global-bundle.pem \
      --ssl-mode=VERIFY_IDENTITY \
      -e "
        CREATE USER IF NOT EXISTS 'iam_db_user'@'%'
        IDENTIFIED WITH AWSAuthenticationPlugin AS 'RDS';

        GRANT SELECT, INSERT, UPDATE, DELETE
        ON appdb.*
        TO 'iam_db_user'@'%';
      "

    unset MASTER_PASSWORD
    unset MASTER_JSON

    # Create connection script.
    cat > /home/ubuntu/connect-rds-iam.sh <<'SCRIPT'
    #!/bin/bash
    set -e

    export AWS_DEFAULT_REGION="${data.aws_region.current.name}"

    RDS_HOST="${aws_db_instance.main.address}"
    RDS_PORT="3306"
    DB_NAME="appdb"
    DB_USER="iam_db_user"

    # Generate a fresh IAM authentication token.
    TOKEN=$(aws rds generate-db-auth-token \
      --hostname "$RDS_HOST" \
      --port "$RDS_PORT" \
      --region "$AWS_DEFAULT_REGION" \
      --username "$DB_USER")

    # Connect using IAM token instead of a permanent password.
    MYSQL_PWD="$TOKEN" mysql \
      --host="$RDS_HOST" \
      --port="$RDS_PORT" \
      --user="$DB_USER" \
      --ssl-ca=/home/ubuntu/global-bundle.pem \
      --ssl-mode=VERIFY_IDENTITY \
      --enable-cleartext-plugin \
      "$DB_NAME"
    SCRIPT

    chown ubuntu:ubuntu /home/ubuntu/connect-rds-iam.sh
    chmod 700 /home/ubuntu/connect-rds-iam.sh
  EOF

  depends_on = [
    aws_db_instance.main,
    aws_iam_role_policy_attachment.ssm,
    aws_iam_role_policy.rds_connect
  ]

  tags = {
    Name = "rds-iam-client"
  }
}

# --------------------------------------------------
# OUTPUTS
# --------------------------------------------------

output "rds_endpoint" {
  value = aws_db_instance.main.address
}

output "rds_port" {
  value = aws_db_instance.main.port
}

output "rds_database" {
  value = aws_db_instance.main.db_name
}

output "rds_resource_id" {
  value = aws_db_instance.main.resource_id
}

output "rds_master_secret_arn" {
  value = aws_db_instance.main.master_user_secret[0].secret_arn
}

output "ec2_instance_id" {
  value = aws_instance.client.id
}

output "ec2_private_ip" {
  value = aws_instance.client.private_ip
}
