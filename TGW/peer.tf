
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  }
}

provider "aws" {
  region = "ap-south-1"
}

# --------------------------------------------------
# AWS ACCOUNT
# --------------------------------------------------

data "aws_caller_identity" "current" {}

# --------------------------------------------------
# VPCS
# --------------------------------------------------

resource "aws_vpc" "vpc_a" {
  cidr_block           = "10.10.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "vpc-a"
  }
}

resource "aws_vpc" "vpc_b" {
  cidr_block           = "10.20.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "vpc-b"
  }
}

# --------------------------------------------------
# PRIVATE SUBNETS
# --------------------------------------------------

resource "aws_subnet" "subnet_a" {
  vpc_id            = aws_vpc.vpc_a.id
  cidr_block        = "10.10.1.0/24"
  availability_zone = "ap-south-1a"

  tags = {
    Name = "subnet-a"
  }
}

resource "aws_subnet" "subnet_b" {
  vpc_id            = aws_vpc.vpc_b.id
  cidr_block        = "10.20.1.0/24"
  availability_zone = "ap-south-1a"

  tags = {
    Name = "subnet-b"
  }
}

# --------------------------------------------------
# TRANSIT GATEWAY A
# --------------------------------------------------

resource "aws_ec2_transit_gateway" "tgw_a" {
  description                     = "Transit Gateway A"
  default_route_table_association = "enable"
  default_route_table_propagation = "enable"

  tags = {
    Name = "tgw-a"
  }
}

# --------------------------------------------------
# TRANSIT GATEWAY B
# --------------------------------------------------

resource "aws_ec2_transit_gateway" "tgw_b" {
  description                     = "Transit Gateway B"
  default_route_table_association = "enable"
  default_route_table_propagation = "enable"

  tags = {
    Name = "tgw-b"
  }
}

# --------------------------------------------------
# TGW VPC ATTACHMENT A
# --------------------------------------------------

resource "aws_ec2_transit_gateway_vpc_attachment" "attachment_a" {
  subnet_ids         = [aws_subnet.subnet_a.id]
  transit_gateway_id = aws_ec2_transit_gateway.tgw_a.id
  vpc_id             = aws_vpc.vpc_a.id

  tags = {
    Name = "tgw-a-vpc-attachment"
  }
}

# --------------------------------------------------
# TGW VPC ATTACHMENT B
# --------------------------------------------------

resource "aws_ec2_transit_gateway_vpc_attachment" "attachment_b" {
  subnet_ids         = [aws_subnet.subnet_b.id]
  transit_gateway_id = aws_ec2_transit_gateway.tgw_b.id
  vpc_id             = aws_vpc.vpc_b.id

  tags = {
    Name = "tgw-b-vpc-attachment"
  }
}

# --------------------------------------------------
# TGW PEERING ATTACHMENT
# --------------------------------------------------

resource "aws_ec2_transit_gateway_peering_attachment" "peer" {
  transit_gateway_id      = aws_ec2_transit_gateway.tgw_a.id
  peer_transit_gateway_id = aws_ec2_transit_gateway.tgw_b.id
  peer_account_id         = data.aws_caller_identity.current.account_id
  peer_region             = "ap-south-1"

  tags = {
    Name = "tgw-a-to-tgw-b-peering"
  }
}

# --------------------------------------------------
# ACCEPT TGW PEERING
# --------------------------------------------------

resource "aws_ec2_transit_gateway_peering_attachment_accepter" "peer_accept" {
  transit_gateway_attachment_id = aws_ec2_transit_gateway_peering_attachment.peer.id

  tags = {
    Name = "tgw-peering-accepted"
  }
}

# --------------------------------------------------
# TGW A ROUTE TO VPC B
# --------------------------------------------------

resource "aws_ec2_transit_gateway_route" "tgw_a_to_vpc_b" {
  destination_cidr_block         = "10.20.0.0/16"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_peering_attachment.peer.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway.tgw_a.association_default_route_table_id

  depends_on = [
    aws_ec2_transit_gateway_peering_attachment_accepter.peer_accept
  ]
}

# --------------------------------------------------
# TGW B ROUTE TO VPC A
# --------------------------------------------------

resource "aws_ec2_transit_gateway_route" "tgw_b_to_vpc_a" {
  destination_cidr_block         = "10.10.0.0/16"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_peering_attachment.peer.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway.tgw_b.association_default_route_table_id

  depends_on = [
    aws_ec2_transit_gateway_peering_attachment_accepter.peer_accept
  ]
}

# --------------------------------------------------
# EC2 SECURITY GROUP A
# --------------------------------------------------

resource "aws_security_group" "sg_a" {
  name   = "sg-vpc-a"
  vpc_id = aws_vpc.vpc_a.id

  ingress {
    description = "ICMP from VPC B"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["10.20.0.0/16"]
  }

  ingress {
    description = "SSH from VPC B"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["10.20.0.0/16"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "sg-vpc-a"
  }
}

# --------------------------------------------------
# EC2 SECURITY GROUP B
# --------------------------------------------------

resource "aws_security_group" "sg_b" {
  name   = "sg-vpc-b"
  vpc_id = aws_vpc.vpc_b.id

  ingress {
    description = "ICMP from VPC A"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["10.10.0.0/16"]
  }

  ingress {
    description = "SSH from VPC A"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["10.10.0.0/16"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "sg-vpc-b"
  }
}

# --------------------------------------------------
# VPC A - SSM ENDPOINT SECURITY GROUP
# --------------------------------------------------

resource "aws_security_group" "ssm_endpoint_sg_a" {
  name        = "ssm-endpoint-sg-a"
  description = "Allow HTTPS from EC2 in VPC A to SSM endpoints"
  vpc_id      = aws_vpc.vpc_a.id

  ingress {
    description     = "HTTPS from EC2 A"
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    security_groups = [aws_security_group.sg_a.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "ssm-endpoint-sg-a"
  }
}

# --------------------------------------------------
# VPC B - SSM ENDPOINT SECURITY GROUP
# --------------------------------------------------

resource "aws_security_group" "ssm_endpoint_sg_b" {
  name        = "ssm-endpoint-sg-b"
  description = "Allow HTTPS from EC2 in VPC B to SSM endpoints"
  vpc_id      = aws_vpc.vpc_b.id

  ingress {
    description     = "HTTPS from EC2 B"
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    security_groups = [aws_security_group.sg_b.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "ssm-endpoint-sg-b"
  }
}

# --------------------------------------------------
# VPC A - SSM INTERFACE ENDPOINT
# --------------------------------------------------

resource "aws_vpc_endpoint" "ssm_a" {
  vpc_id              = aws_vpc.vpc_a.id
  service_name        = "com.amazonaws.ap-south-1.ssm"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.subnet_a.id]
  security_group_ids  = [aws_security_group.ssm_endpoint_sg_a.id]
  private_dns_enabled = true

  tags = {
    Name = "ssm-endpoint-vpc-a"
  }
}

# --------------------------------------------------
# VPC A - SSM MESSAGES ENDPOINT
# --------------------------------------------------

resource "aws_vpc_endpoint" "ssmmessages_a" {
  vpc_id              = aws_vpc.vpc_a.id
  service_name        = "com.amazonaws.ap-south-1.ssmmessages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.subnet_a.id]
  security_group_ids  = [aws_security_group.ssm_endpoint_sg_a.id]
  private_dns_enabled = true

  tags = {
    Name = "ssmmessages-endpoint-vpc-a"
  }
}

# --------------------------------------------------
# VPC A - EC2 MESSAGES ENDPOINT
# --------------------------------------------------

resource "aws_vpc_endpoint" "ec2messages_a" {
  vpc_id              = aws_vpc.vpc_a.id
  service_name        = "com.amazonaws.ap-south-1.ec2messages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.subnet_a.id]
  security_group_ids  = [aws_security_group.ssm_endpoint_sg_a.id]
  private_dns_enabled = true

  tags = {
    Name = "ec2messages-endpoint-vpc-a"
  }
}

# --------------------------------------------------
# VPC B - SSM INTERFACE ENDPOINT
# --------------------------------------------------

resource "aws_vpc_endpoint" "ssm_b" {
  vpc_id              = aws_vpc.vpc_b.id
  service_name        = "com.amazonaws.ap-south-1.ssm"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.subnet_b.id]
  security_group_ids  = [aws_security_group.ssm_endpoint_sg_b.id]
  private_dns_enabled = true

  tags = {
    Name = "ssm-endpoint-vpc-b"
  }
}

# --------------------------------------------------
# VPC B - SSM MESSAGES ENDPOINT
# --------------------------------------------------

resource "aws_vpc_endpoint" "ssmmessages_b" {
  vpc_id              = aws_vpc.vpc_b.id
  service_name        = "com.amazonaws.ap-south-1.ssmmessages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.subnet_b.id]
  security_group_ids  = [aws_security_group.ssm_endpoint_sg_b.id]
  private_dns_enabled = true

  tags = {
    Name = "ssmmessages-endpoint-vpc-b"
  }
}

# --------------------------------------------------
# VPC B - EC2 MESSAGES ENDPOINT
# --------------------------------------------------

resource "aws_vpc_endpoint" "ec2messages_b" {
  vpc_id              = aws_vpc.vpc_b.id
  service_name        = "com.amazonaws.ap-south-1.ec2messages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.subnet_b.id]
  security_group_ids  = [aws_security_group.ssm_endpoint_sg_b.id]
  private_dns_enabled = true

  tags = {
    Name = "ec2messages-endpoint-vpc-b"
  }
}

# --------------------------------------------------
# IAM ROLE FOR SSM
# --------------------------------------------------

resource "aws_iam_role" "ssm_role" {
  name = "tgw-peering-ssm-role"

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

resource "aws_iam_role_policy_attachment" "ssm_policy" {
  role       = aws_iam_role.ssm_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ssm_profile" {
  name = "tgw-peering-ssm-profile"
  role = aws_iam_role.ssm_role.name
}

# --------------------------------------------------
# AMAZON LINUX 2023 AMI
# --------------------------------------------------

data "aws_ami" "amazon_linux" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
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

# --------------------------------------------------
# EC2 INSTANCE A
# --------------------------------------------------

resource "aws_instance" "ec2_a" {
  ami                         = data.aws_ami.amazon_linux.id
  instance_type               = "t3.micro"
  subnet_id                   = aws_subnet.subnet_a.id
  vpc_security_group_ids      = [aws_security_group.sg_a.id]
  iam_instance_profile        = aws_iam_instance_profile.ssm_profile.name
  associate_public_ip_address = false

  tags = {
    Name = "ec2-vpc-a"
  }

  depends_on = [
    aws_ec2_transit_gateway_vpc_attachment.attachment_a,
    aws_ec2_transit_gateway_route.tgw_a_to_vpc_b,
    aws_route_table_association.association_a,
    aws_vpc_endpoint.ssm_a,
    aws_vpc_endpoint.ssmmessages_a,
    aws_vpc_endpoint.ec2messages_a
  ]
}

# --------------------------------------------------
# EC2 INSTANCE B
# --------------------------------------------------

resource "aws_instance" "ec2_b" {
  ami                         = data.aws_ami.amazon_linux.id
  instance_type               = "t3.micro"
  subnet_id                   = aws_subnet.subnet_b.id
  vpc_security_group_ids      = [aws_security_group.sg_b.id]
  iam_instance_profile        = aws_iam_instance_profile.ssm_profile.name
  associate_public_ip_address = false

  tags = {
    Name = "ec2-vpc-b"
  }

  depends_on = [
    aws_ec2_transit_gateway_vpc_attachment.attachment_b,
    aws_ec2_transit_gateway_route.tgw_b_to_vpc_a,
    aws_route_table_association.association_b,
    aws_vpc_endpoint.ssm_b,
    aws_vpc_endpoint.ssmmessages_b,
    aws_vpc_endpoint.ec2messages_b
  ]
}

# --------------------------------------------------
# VPC A ROUTE TABLE
# --------------------------------------------------

resource "aws_route_table" "rt_a" {
  vpc_id = aws_vpc.vpc_a.id

  route {
    cidr_block         = "10.20.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw_a.id
  }

  tags = {
    Name = "rt-vpc-a"
  }
}

# --------------------------------------------------
# VPC B ROUTE TABLE
# --------------------------------------------------

resource "aws_route_table" "rt_b" {
  vpc_id = aws_vpc.vpc_b.id

  route {
    cidr_block         = "10.10.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw_b.id
  }

  tags = {
    Name = "rt-vpc-b"
  }
}

# --------------------------------------------------
# VPC ROUTE TABLE ASSOCIATIONS
# --------------------------------------------------

resource "aws_route_table_association" "association_a" {
  subnet_id      = aws_subnet.subnet_a.id
  route_table_id = aws_route_table.rt_a.id
}

resource "aws_route_table_association" "association_b" {
  subnet_id      = aws_subnet.subnet_b.id
  route_table_id = aws_route_table.rt_b.id
}

# --------------------------------------------------
# OUTPUTS
# --------------------------------------------------

output "vpc_a_id" {
  value = aws_vpc.vpc_a.id
}

output "vpc_b_id" {
  value = aws_vpc.vpc_b.id
}

output "tgw_a_id" {
  value = aws_ec2_transit_gateway.tgw_a.id
}

output "tgw_b_id" {
  value = aws_ec2_transit_gateway.tgw_b.id
}

output "tgw_peering_attachment_id" {
  value = aws_ec2_transit_gateway_peering_attachment.peer.id
}

output "ec2_a_private_ip" {
  value = aws_instance.ec2_a.private_ip
}

output "ec2_b_private_ip" {
  value = aws_instance.ec2_b.private_ip
}

output "ssm_endpoint_a_ids" {
  value = [
    aws_vpc_endpoint.ssm_a.id,
    aws_vpc_endpoint.ssmmessages_a.id,
    aws_vpc_endpoint.ec2messages_a.id
  ]
}

output "ssm_endpoint_b_ids" {
  value = [
    aws_vpc_endpoint.ssm_b.id,
    aws_vpc_endpoint.ssmmessages_b.id,
    aws_vpc_endpoint.ec2messages_b.id
  ]
}
