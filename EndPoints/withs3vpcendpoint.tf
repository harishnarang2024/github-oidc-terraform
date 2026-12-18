provider "aws" {
  region = "ap-south-1"
}

# Latest Ubuntu 24.04 AMI
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# VPC
resource "aws_vpc" "harishvpc" {
  cidr_block           = "192.168.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "harishvpc"
  }
}

# Private subnet
resource "aws_subnet" "private" {
  vpc_id            = aws_vpc.harishvpc.id
  cidr_block        = "192.168.2.0/24"
  availability_zone = "ap-south-1b"

  tags = {
    Name = "private-subnet"
  }
}

# Private route table
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.harishvpc.id

  tags = {
    Name = "private-rt"
  }
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

# S3 bucket
resource "aws_s3_bucket" "testbucket" {
  bucket = "testbucket"
}

# S3 Gateway Endpoint
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.harishvpc.id
  service_name      = "com.amazonaws.ap-south-1.s3"
  vpc_endpoint_type = "Gateway"

  route_table_ids = [
    aws_route_table.private.id
  ]

  tags = {
    Name = "s3-gateway-endpoint"
  }
}

# EC2 security group
resource "aws_security_group" "ec2_sg" {
  name   = "private-ec2-sg"
  vpc_id = aws_vpc.harishvpc.id

  # No inbound access required for this example.

  egress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "private-ec2-sg"
  }
}

# IAM role
resource "aws_iam_role" "ec2_role" {
  name = "private-ec2-s3-role"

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

# IAM permission to download AWS CLI ZIP from S3
resource "aws_iam_role_policy" "s3_cli_installer" {
  name = "s3-cli-installer-access"
  role = aws_iam_role.ec2_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "s3:GetObject"
      ]
      Resource = "${aws_s3_bucket.testbucket.arn}/installers/*"
    }]
  })
}

# SSM permissions
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Instance profile
resource "aws_iam_instance_profile" "ec2_profile" {
  name = "private-ec2-profile"
  role = aws_iam_role.ec2_role.name
}

# Endpoint security group
resource "aws_security_group" "endpoint_sg" {
  name   = "ssm-endpoint-sg"
  vpc_id = aws_vpc.harishvpc.id

  ingress {
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    security_groups = [aws_security_group.ec2_sg.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# SSM interface endpoint
resource "aws_vpc_endpoint" "ssm" {
  vpc_id              = aws_vpc.harishvpc.id
  service_name        = "com.amazonaws.ap-south-1.ssm"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.endpoint_sg.id]
  private_dns_enabled = true
}

# SSM Messages endpoint
resource "aws_vpc_endpoint" "ssmmessages" {
  vpc_id              = aws_vpc.harishvpc.id
  service_name        = "com.amazonaws.ap-south-1.ssmmessages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.endpoint_sg.id]
  private_dns_enabled = true
}

# EC2 Messages endpoint
resource "aws_vpc_endpoint" "ec2messages" {
  vpc_id              = aws_vpc.harishvpc.id
  service_name        = "com.amazonaws.ap-south-1.ec2messages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.endpoint_sg.id]
  private_dns_enabled = true
}

# Private EC2 instance
resource "aws_instance" "kopal1" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t2.micro"
  subnet_id              = aws_subnet.private.id
  vpc_security_group_ids = [aws_security_group.ec2_sg.id]
  iam_instance_profile   = aws_iam_instance_profile.ec2_profile.name

  associate_public_ip_address = false

  user_data = <<-EOF
    #!/bin/bash
    set -euxo pipefail

    # Download AWS CLI ZIP from S3 using boto3
    python3 - <<'PY'
import boto3

s3 = boto3.client("s3", region_name="ap-south-1")

s3.download_file(
    "testbucket",
    "installers/awscliv2.zip",
    "/tmp/awscliv2.zip"
)
PY

    # Install AWS CLI
    unzip /tmp/awscliv2.zip -d /tmp
    /tmp/aws/install

    # Verify AWS CLI
    /usr/local/bin/aws --version

    # Verify S3 access
    /usr/local/bin/aws s3 ls s3://testbucket
  EOF

  depends_on = [
    aws_vpc_endpoint.s3,
    aws_vpc_endpoint.ssm,
    aws_vpc_endpoint.ssmmessages,
    aws_vpc_endpoint.ec2messages,
    aws_iam_role_policy.s3_cli_installer,
    aws_iam_role_policy_attachment.ssm,
    aws_route_table_association.private
  ]

  tags = {
    Name = "kopal1"
  }
}

# Outputs
output "ubuntu_ami_id" {
  value = data.aws_ami.ubuntu.id
}

output "private_ec2_id" {
  value = aws_instance.kopal1.id
}

output "private_ec2_ip" {
  value = aws_instance.kopal1.private_ip
}

output "s3_bucket_name" {
  value = aws_s3_bucket.testbucket.bucket
}
###########################

curl -fSL https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip  -o awscliv2.zip
aws s3 cp awscliv2.zip s3://testbucket/installers/awscliv2.zip

######################################################
