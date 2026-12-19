
# ==========================================================
# CENTRALIZED INTERNET ACCESS USING AWS TRANSIT GATEWAY
# Region: ap-south-1
#
# Spoke A: 10.10.0.0/16
# Spoke B: 10.20.0.0/16
# Shared : 10.30.0.0/16
#
# Two private EC2 instances
# One centralized NAT Gateway
# SSM interface endpoints in both spoke VPCs
# TGW default association and propagation ENABLED
# All VPC routes are INLINE
# ==========================================================

provider "aws" {
  region = "ap-south-1"
}

# ==========================================================
# 1. VPCS
# ==========================================================

resource "aws_vpc" "spoke_a" {
  cidr_block           = "10.10.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "spoke-a"
  }
}

resource "aws_vpc" "spoke_b" {
  cidr_block           = "10.20.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "spoke-b"
  }
}

resource "aws_vpc" "shared" {
  cidr_block           = "10.30.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "shared-vpc"
  }
}

# ==========================================================
# 2. SUBNETS
# ==========================================================

resource "aws_subnet" "spoke_a_private" {
  vpc_id            = aws_vpc.spoke_a.id
  cidr_block        = "10.10.1.0/24"
  availability_zone = "ap-south-1a"

  tags = {
    Name = "spoke-a-private"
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
    Name = "shared-tgw"
  }
}

# ==========================================================
# 3. INTERNET GATEWAY
# ==========================================================

resource "aws_internet_gateway" "shared" {
  vpc_id = aws_vpc.shared.id

  tags = {
    Name = "shared-igw"
  }
}

# ==========================================================
# 4. CENTRALIZED NAT GATEWAY
# ==========================================================

resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "central-nat-eip"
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

# ==========================================================
# 5. TRANSIT GATEWAY
# DEFAULT ASSOCIATION AND PROPAGATION ENABLED
# ==========================================================

resource "aws_ec2_transit_gateway" "main" {
  description = "Centralized Internet Transit Gateway"

  default_route_table_association = "enable"
  default_route_table_propagation = "enable"

  tags = {
    Name = "central-tgw"
  }
}

# ==========================================================
# 6. TGW VPC ATTACHMENTS
#
# AWS automatically:
# - Associates each attachment with default TGW route table
# - Propagates each VPC CIDR into default TGW route table
# ==========================================================

resource "aws_ec2_transit_gateway_vpc_attachment" "spoke_a" {
  transit_gateway_id = aws_ec2_transit_gateway.main.id
  vpc_id             = aws_vpc.spoke_a.id
  subnet_ids         = [aws_subnet.spoke_a_private.id]

  tags = {
    Name = "spoke-a-attachment"
  }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "spoke_b" {
  transit_gateway_id = aws_ec2_transit_gateway.main.id
  vpc_id             = aws_vpc.spoke_b.id
  subnet_ids         = [aws_subnet.spoke_b_private.id]

  tags = {
    Name = "spoke-b-attachment"
  }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "shared" {
  transit_gateway_id = aws_ec2_transit_gateway.main.id
  vpc_id             = aws_vpc.shared.id
  subnet_ids         = [aws_subnet.shared_tgw.id]

  tags = {
    Name = "shared-attachment"
  }
}

# ==========================================================
# 7. TGW DEFAULT ROUTE
# Internet-bound traffic goes to Shared VPC attachment
# ==========================================================

resource "aws_ec2_transit_gateway_route" "default" {
  destination_cidr_block        = "0.0.0.0/0"
  transit_gateway_attachment_id = aws_ec2_transit_gateway_vpc_attachment.shared.id

  transit_gateway_route_table_id = aws_ec2_transit_gateway.main.association_default_route_table_id
}

# ==========================================================
# 8. VPC ROUTE TABLES - ALL ROUTES INLINE
# ==========================================================

# Spoke A: Send outbound traffic to TGW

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

# Spoke B: Send outbound traffic to TGW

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

# Shared VPC TGW subnet: Send traffic to NAT Gateway

resource "aws_route_table" "shared_private" {
  vpc_id = aws_vpc.shared.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.central.id
  }

  tags = {
    Name = "shared-private-rt"
  }
}

# Shared VPC public subnet:
# Internet traffic -> IGW
# Return traffic -> TGW

resource "aws_route_table" "shared_public" {
  vpc_id = aws_vpc.shared.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.shared.id
  }

  route {
    cidr_block         = "10.10.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.main.id
  }

  route {
    cidr_block         = "10.20.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.main.id
  }

  tags = {
    Name = "shared-public-rt"
  }
}

# ==========================================================
# 9. VPC SUBNET ROUTE TABLE ASSOCIATIONS
# ==========================================================

resource "aws_route_table_association" "spoke_a" {
  subnet_id      = aws_subnet.spoke_a_private.id
  route_table_id = aws_route_table.spoke_a.id
}

resource "aws_route_table_association" "spoke_b" {
  subnet_id      = aws_subnet.spoke_b_private.id
  route_table_id = aws_route_table.spoke_b.id
}

resource "aws_route_table_association" "shared_public" {
  subnet_id      = aws_subnet.shared_public.id
  route_table_id = aws_route_table.shared_public.id
}

resource "aws_route_table_association" "shared_tgw" {
  subnet_id      = aws_subnet.shared_tgw.id
  route_table_id = aws_route_table.shared_private.id
}

# ==========================================================
# 10. EC2 SECURITY GROUPS
# ==========================================================

resource "aws_security_group" "spoke_a_ec2" {
  name   = "spoke-a-ec2-sg"
  vpc_id = aws_vpc.spoke_a.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "spoke-a-ec2-sg"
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

  tags = {
    Name = "spoke-b-ec2-sg"
  }
}

# ==========================================================
# 11. SSM ENDPOINT SECURITY GROUPS
# ==========================================================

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

# ==========================================================
# 12. SSM INTERFACE ENDPOINTS - SPOKE A
# ==========================================================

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

# ==========================================================
# 13. SSM INTERFACE ENDPOINTS - SPOKE B
# ==========================================================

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

# ==========================================================
# 14. IAM ROLE FOR SSM
# ==========================================================

resource "aws_iam_role" "ssm" {
  name = "centralized-nat-ssm-role"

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
  role       = aws_iam_role.ssm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ssm" {
  name = "centralized-nat-ssm-profile"
  role = aws_iam_role.ssm.name
}

# ==========================================================
# 15. AMAZON LINUX 2023 AMI
# ==========================================================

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

# ==========================================================
# 16. PRIVATE EC2 - SPOKE A
# ==========================================================

resource "aws_instance" "spoke_a" {
  ami                         = data.aws_ami.amazon_linux.id
  instance_type               = "t3.micro"
  subnet_id                   = aws_subnet.spoke_a_private.id
  vpc_security_group_ids      = [aws_security_group.spoke_a_ec2.id]
  associate_public_ip_address = false
  iam_instance_profile        = aws_iam_instance_profile.ssm.name

  tags = {
    Name = "spoke-a-ec2"
  }

  depends_on = [
    aws_vpc_endpoint.spoke_a_ssm,
    aws_vpc_endpoint.spoke_a_ssmmessages,
    aws_vpc_endpoint.spoke_a_ec2messages,
    aws_ec2_transit_gateway_route.default
  ]
}

# ==========================================================
# 17. PRIVATE EC2 - SPOKE B
# ==========================================================

resource "aws_instance" "spoke_b" {
  ami                         = data.aws_ami.amazon_linux.id
  instance_type               = "t3.micro"
  subnet_id                   = aws_subnet.spoke_b_private.id
  vpc_security_group_ids      = [aws_security_group.spoke_b_ec2.id]
  associate_public_ip_address = false
  iam_instance_profile        = aws_iam_instance_profile.ssm.name

  tags = {
    Name = "spoke-b-ec2"
  }

  depends_on = [
    aws_vpc_endpoint.spoke_b_ssm,
    aws_vpc_endpoint.spoke_b_ssmmessages,
    aws_vpc_endpoint.spoke_b_ec2messages,
    aws_ec2_transit_gateway_route.default
  ]
}
