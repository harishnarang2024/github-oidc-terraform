terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "ap-south-1"
}

# =====================================================
# LATEST AMAZON LINUX 2023 AMI
# =====================================================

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
}

# =====================================================
# VPC 1 - SPOKE A
# =====================================================

resource "aws_vpc" "spoke_a" {
  cidr_block           = "10.10.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "spoke-a"
  }
}

resource "aws_subnet" "spoke_a_private" {
  vpc_id            = aws_vpc.spoke_a.id
  cidr_block        = "10.10.1.0/24"
  availability_zone = "ap-south-1a"

  tags = {
    Name = "spoke-a-private"
  }
}

# =====================================================
# VPC 2 - SPOKE B
# =====================================================

resource "aws_vpc" "spoke_b" {
  cidr_block           = "10.20.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "spoke-b"
  }
}

resource "aws_subnet" "spoke_b_private" {
  vpc_id            = aws_vpc.spoke_b.id
  cidr_block        = "10.20.1.0/24"
  availability_zone = "ap-south-1a"

  tags = {
    Name = "spoke-b-private"
  }
}

# =====================================================
# VPC 3 - SHARED EGRESS VPC
# =====================================================

resource "aws_vpc" "shared" {
  cidr_block           = "10.30.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "shared-egress-vpc"
  }
}

resource "aws_subnet" "shared_public" {
  vpc_id                  = aws_vpc.shared.id
  cidr_block              = "10.30.1.0/24"
  availability_zone       = "ap-south-1a"
  map_public_ip_on_launch = true

  tags = {
    Name = "shared-public"
  }
}

resource "aws_subnet" "shared_tgw" {
  vpc_id            = aws_vpc.shared.id
  cidr_block        = "10.30.2.0/24"
  availability_zone = "ap-south-1a"

  tags = {
    Name = "shared-tgw-subnet"
  }
}

# =====================================================
# INTERNET GATEWAY
# =====================================================

resource "aws_internet_gateway" "shared" {
  vpc_id = aws_vpc.shared.id

  tags = {
    Name = "shared-igw"
  }
}

# =====================================================
# TRANSIT GATEWAY
# =====================================================

resource "aws_ec2_transit_gateway" "main" {
  description = "Centralized Internet Egress"

  amazon_side_asn = 64512

  default_route_table_association = "disable"
  default_route_table_propagation = "disable"

  dns_support = "enable"

  tags = {
    Name = "central-tgw"
  }
}

# =====================================================
# SHARED PUBLIC ROUTE TABLE
# NAT GATEWAY SUBNET
#
# All three routes are INLINE.
# =====================================================

resource "aws_route_table" "shared_public" {
  vpc_id = aws_vpc.shared.id

  # Internet traffic from NAT Gateway
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.shared.id
  }

  # Return traffic to Spoke A
  route {
    cidr_block         = "10.10.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.main.id
  }

  # Return traffic to Spoke B
  route {
    cidr_block         = "10.20.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.main.id
  }

  tags = {
    Name = "shared-public-rt"
  }
}

resource "aws_route_table_association" "shared_public" {
  subnet_id      = aws_subnet.shared_public.id
  route_table_id = aws_route_table.shared_public.id
}

# =====================================================
# CENTRAL NAT GATEWAY
# =====================================================

resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "shared-nat-eip"
  }
}

resource "aws_nat_gateway" "central" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.shared_public.id

  depends_on = [
    aws_internet_gateway.shared
  ]

  tags = {
    Name = "central-nat"
  }
}

# =====================================================
# SHARED TGW SUBNET ROUTE TABLE
# Default route to central NAT Gateway
# =====================================================

resource "aws_route_table" "shared_tgw" {
  vpc_id = aws_vpc.shared.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.central.id
  }

  tags = {
    Name = "shared-tgw-rt"
  }
}

resource "aws_route_table_association" "shared_tgw" {
  subnet_id      = aws_subnet.shared_tgw.id
  route_table_id = aws_route_table.shared_tgw.id
}

# =====================================================
# TGW ATTACHMENT - SPOKE A
# =====================================================

resource "aws_ec2_transit_gateway_vpc_attachment" "spoke_a" {
  transit_gateway_id = aws_ec2_transit_gateway.main.id
  vpc_id             = aws_vpc.spoke_a.id
  subnet_ids         = [aws_subnet.spoke_a_private.id]

  tags = {
    Name = "spoke-a-tgw"
  }
}

# =====================================================
# TGW ATTACHMENT - SPOKE B
# =====================================================

resource "aws_ec2_transit_gateway_vpc_attachment" "spoke_b" {
  transit_gateway_id = aws_ec2_transit_gateway.main.id
  vpc_id             = aws_vpc.spoke_b.id
  subnet_ids         = [aws_subnet.spoke_b_private.id]

  tags = {
    Name = "spoke-b-tgw"
  }
}

# =====================================================
# TGW ATTACHMENT - SHARED VPC
# =====================================================

resource "aws_ec2_transit_gateway_vpc_attachment" "shared" {
  transit_gateway_id = aws_ec2_transit_gateway.main.id
  vpc_id             = aws_vpc.shared.id
  subnet_ids         = [aws_subnet.shared_tgw.id]

  tags = {
    Name = "shared-tgw"
  }
}

# =====================================================
# TGW ROUTE TABLE
# =====================================================

resource "aws_ec2_transit_gateway_route_table" "main" {
  transit_gateway_id = aws_ec2_transit_gateway.main.id

  tags = {
    Name = "central-tgw-rt"
  }
}

# Associate Spoke A
resource "aws_ec2_transit_gateway_route_table_association" "spoke_a" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.spoke_a.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

# Associate Spoke B
resource "aws_ec2_transit_gateway_route_table_association" "spoke_b" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.spoke_b.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

# Associate Shared VPC
resource "aws_ec2_transit_gateway_route_table_association" "shared" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.shared.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

# Propagate Spoke A CIDR
resource "aws_ec2_transit_gateway_route_table_propagation" "spoke_a" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.spoke_a.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

# Propagate Spoke B CIDR
resource "aws_ec2_transit_gateway_route_table_propagation" "spoke_b" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.spoke_b.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

# Propagate Shared VPC CIDR
resource "aws_ec2_transit_gateway_route_table_propagation" "shared" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.shared.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

# Default traffic from spokes goes to Shared VPC
resource "aws_ec2_transit_gateway_route" "default" {
  destination_cidr_block         = "0.0.0.0/0"
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.shared.id
}

# =====================================================
# SPOKE A ROUTE TABLE
# Inline default route to TGW
# =====================================================

resource "aws_route_table" "spoke_a" {
  vpc_id = aws_vpc.spoke_a.id

  route {
    cidr_block         = "0.0.0.0/0"
    transit_gateway_id = aws_ec2_transit_gateway.main.id
  }

  tags = {
    Name = "spoke-a-rt"
  }
}

resource "aws_route_table_association" "spoke_a" {
  subnet_id      = aws_subnet.spoke_a_private.id
  route_table_id = aws_route_table.spoke_a.id
}

# =====================================================
# SPOKE B ROUTE TABLE
# Inline default route to TGW
# =====================================================

resource "aws_route_table" "spoke_b" {
  vpc_id = aws_vpc.spoke_b.id

  route {
    cidr_block         = "0.0.0.0/0"
    transit_gateway_id = aws_ec2_transit_gateway.main.id
  }

  tags = {
    Name = "spoke-b-rt"
  }
}

resource "aws_route_table_association" "spoke_b" {
  subnet_id      = aws_subnet.spoke_b_private.id
  route_table_id = aws_route_table.spoke_b.id
}

# =====================================================
# IAM ROLE FOR SSM
# =====================================================

resource "aws_iam_role" "ec2_ssm" {
  name = "centralized-egress-ec2-ssm-role"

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
  role       = aws_iam_role.ec2_ssm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2" {
  name = "centralized-egress-ec2-profile"
  role = aws_iam_role.ec2_ssm.name
}

# =====================================================
# EC2 SECURITY GROUPS
# =====================================================

resource "aws_security_group" "spoke_a_ec2" {
  name   = "spoke-a-ec2-sg"
  vpc_id = aws_vpc.spoke_a.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "spoke_b_ec2" {
  name   = "spoke-b-ec2-sg"
  vpc_id = aws_vpc.spoke_b.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# =====================================================
# SSM ENDPOINT SECURITY GROUPS
# =====================================================

resource "aws_security_group" "spoke_a_endpoint" {
  name   = "spoke-a-endpoint-sg"
  vpc_id = aws_vpc.spoke_a.id

  ingress {
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    security_groups = [aws_security_group.spoke_a_ec2.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "spoke_b_endpoint" {
  name   = "spoke-b-endpoint-sg"
  vpc_id = aws_vpc.spoke_b.id

  ingress {
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    security_groups = [aws_security_group.spoke_b_ec2.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# =====================================================
# SSM ENDPOINTS - SPOKE A
# =====================================================

resource "aws_vpc_endpoint" "spoke_a_ssm" {
  vpc_id              = aws_vpc.spoke_a.id
  service_name        = "com.amazonaws.ap-south-1.ssm"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.spoke_a_private.id]
  security_group_ids  = [aws_security_group.spoke_a_endpoint.id]
  private_dns_enabled = true
}

resource "aws_vpc_endpoint" "spoke_a_ssmmessages" {
  vpc_id              = aws_vpc.spoke_a.id
  service_name        = "com.amazonaws.ap-south-1.ssmmessages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.spoke_a_private.id]
  security_group_ids  = [aws_security_group.spoke_a_endpoint.id]
  private_dns_enabled = true
}

resource "aws_vpc_endpoint" "spoke_a_ec2messages" {
  vpc_id              = aws_vpc.spoke_a.id
  service_name        = "com.amazonaws.ap-south-1.ec2messages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.spoke_a_private.id]
  security_group_ids  = [aws_security_group.spoke_a_endpoint.id]
  private_dns_enabled = true
}

# =====================================================
# SSM ENDPOINTS - SPOKE B
# =====================================================

resource "aws_vpc_endpoint" "spoke_b_ssm" {
  vpc_id              = aws_vpc.spoke_b.id
  service_name        = "com.amazonaws.ap-south-1.ssm"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.spoke_b_private.id]
  security_group_ids  = [aws_security_group.spoke_b_endpoint.id]
  private_dns_enabled = true
}

resource "aws_vpc_endpoint" "spoke_b_ssmmessages" {
  vpc_id              = aws_vpc.spoke_b.id
  service_name        = "com.amazonaws.ap-south-1.ssmmessages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.spoke_b_private.id]
  security_group_ids  = [aws_security_group.spoke_b_endpoint.id]
  private_dns_enabled = true
}

resource "aws_vpc_endpoint" "spoke_b_ec2messages" {
  vpc_id              = aws_vpc.spoke_b.id
  service_name        = "com.amazonaws.ap-south-1.ec2messages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.spoke_b_private.id]
  security_group_ids  = [aws_security_group.spoke_b_endpoint.id]
  private_dns_enabled = true
}

# =====================================================
# PRIVATE EC2 - SPOKE A
# =====================================================

resource "aws_instance" "spoke_a" {
  ami                    = data.aws_ami.amazon_linux.id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.spoke_a_private.id
  vpc_security_group_ids = [aws_security_group.spoke_a_ec2.id]
  iam_instance_profile   = aws_iam_instance_profile.ec2.name

  associate_public_ip_address = false

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  tags = {
    Name = "spoke-a-private-ec2"
  }

  depends_on = [
    aws_iam_role_policy_attachment.ssm,
    aws_vpc_endpoint.spoke_a_ssm,
    aws_vpc_endpoint.spoke_a_ssmmessages,
    aws_vpc_endpoint.spoke_a_ec2messages,
    aws_ec2_transit_gateway_route.default,
    aws_ec2_transit_gateway_route_table_association.spoke_a,
    aws_ec2_transit_gateway_route_table_association.shared
  ]
}

# =====================================================
# PRIVATE EC2 - SPOKE B
# =====================================================

resource "aws_instance" "spoke_b" {
  ami                    = data.aws_ami.amazon_linux.id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.spoke_b_private.id
  vpc_security_group_ids = [aws_security_group.spoke_b_ec2.id]
  iam_instance_profile   = aws_iam_instance_profile.ec2.name

  associate_public_ip_address = false

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  tags = {
    Name = "spoke-b-private-ec2"
  }

  depends_on = [
    aws_iam_role_policy_attachment.ssm,
    aws_vpc_endpoint.spoke_b_ssm,
    aws_vpc_endpoint.spoke_b_ssmmessages,
    aws_vpc_endpoint.spoke_b_ec2messages,
    aws_ec2_transit_gateway_route.default,
    aws_ec2_transit_gateway_route_table_association.spoke_b,
    aws_ec2_transit_gateway_route_table_association.shared
  ]
}

# =====================================================
# OUTPUTS
# =====================================================

output "transit_gateway_id" {
  value = aws_ec2_transit_gateway.main.id
}

output "nat_public_ip" {
  value = aws_eip.nat.public_ip
}

output "spoke_a_instance_id" {
  value = aws_instance.spoke_a.id
}

output "spoke_b_instance_id" {
  value = aws_instance.spoke_b.id
}

output "spoke_a_private_ip" {
  value = aws_instance.spoke_a.private_ip
}

output "spoke_b_private_ip" {
  value = aws_instance.spoke_b.private_ip
}
