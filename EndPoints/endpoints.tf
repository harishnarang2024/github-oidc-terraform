
provider "aws" {
  region = "ap-south-1"
}


# ---------------- VPC ----------------

resource "aws_vpc" "harishvpc" {
  cidr_block           = "192.168.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "HARISH-VPC1"
  }
}


# ---------------- SUBNETS ----------------

resource "aws_subnet" "harishsubnet" {
  vpc_id                  = aws_vpc.harishvpc.id
  cidr_block              = "192.168.1.0/24"
  availability_zone       = "ap-south-1a"
  map_public_ip_on_launch = true

  tags = {
    Name = "Public-Subnet"
  }
}



resource "aws_subnet" "harishsubnet1" {
  vpc_id            = aws_vpc.harishvpc.id
  cidr_block        = "192.168.2.0/24"
  availability_zone = "ap-south-1b"

  tags = {
    Name = "Private-Subnet"
  }
}

# ---------------- INTERNET GATEWAY ----------------

resource "aws_internet_gateway" "my_vpc_igw" {
  vpc_id = aws_vpc.harishvpc.id

  tags = {
    Name = "My-VPC-Internet-Gateway"
  }
}

# ---------------- PUBLIC ROUTE TABLE ----------------

resource "aws_route_table" "harishpublic" {
  vpc_id = aws_vpc.harishvpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.my_vpc_igw.id
  }

  tags = {
    Name = "PUBLIC"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.harishsubnet.id
  route_table_id = aws_route_table.harishpublic.id
}

# ---------------- NAT GATEWAY ----------------

resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "NAT-EIP"
  }
}

resource "aws_nat_gateway" "nat" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.harishsubnet.id

  depends_on = [
    aws_internet_gateway.my_vpc_igw
  ]

  tags = {
    Name = "My-NAT-Gateway"
  }
}

# ---------------- PRIVATE ROUTE TABLE ----------------

resource "aws_route_table" "harishprivate" {
  vpc_id = aws_vpc.harishvpc.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.nat.id
  }

  tags = {
    Name = "PRIVATE"
  }
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.harishsubnet1.id
  route_table_id = aws_route_table.harishprivate.id
}

# ---------------- SECURITY GROUP ----------------

resource "aws_security_group" "allow_ssh" {
  name        = "interface-traffic-ssh"
  description = "Allow SSH and outbound traffic"
  vpc_id      = aws_vpc.harishvpc.id

  ingress {
    description = "SSH access"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTP access"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Allow outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "allow-all-ssh"
  }
}


# ---------------- EC2 IAM ROLE ----------------

resource "aws_iam_role" "ec2_role" {
  name = "ec2-s3-role"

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

# ---------------- S3 IAM POLICY ----------------

resource "aws_iam_policy" "s3_policy" {
  name = "ec2-s3-policy"

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [{
      Effect = "Allow"

      Action = [
        "s3:ListBucket",
        "s3:GetObject",
        "s3:PutObject",
        "s3:ListAllMyBuckets"
      ]

      Resource = "*"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "attach" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = aws_iam_policy.s3_policy.arn
}

# ---------------- INSTANCE PROFILE ----------------

resource "aws_iam_instance_profile" "this" {
  name = "ec2-profile"
  role = aws_iam_role.ec2_role.name
}

# ---------------- S3 GATEWAY ENDPOINT ----------------

resource "aws_vpc_endpoint" "s31" {
  vpc_id            = aws_vpc.harishvpc.id
  service_name      = "com.amazonaws.ap-south-1.s3"
  vpc_endpoint_type = "Gateway"

  route_table_ids = [
    aws_route_table.harishprivate.id
  ]

  tags = {
    Name = "S3-Gateway-Endpoint"
  }
}

# ---------------- PUBLIC EC2 ----------------

resource "aws_instance" "kopal" {
  ami                         = "ami-0e35ddab05955cf57"
  instance_type               = "t2.micro"
  key_name                    = "testkey"
  vpc_security_group_ids      = [aws_security_group.allow_ssh.id]
  subnet_id                   = aws_subnet.harishsubnet.id
  associate_public_ip_address = true

  user_data = <<-EOF
    #!/bin/bash
    set -euxo pipefail

    apt-get update -y
    apt-get install -y apache2

    echo "harish" > /var/www/html/index.html

    mkdir -p /var/www/html/maa
    echo "maa" > /var/www/html/maa/index.html

    systemctl enable apache2
    systemctl start apache2
  EOF

  tags = {
    Name = "HARRY"
  }
}

# ---------------- PRIVATE EC2 ----------------

resource "aws_instance" "kopal1" {
  ami                    = "ami-0e35ddab05955cf57"
  instance_type          = "t2.micro"
  key_name               = "testkey"
  vpc_security_group_ids = [aws_security_group.allow_ssh.id]
  iam_instance_profile   = aws_iam_instance_profile.this.name
  subnet_id              = aws_subnet.harishsubnet1.id

  user_data = <<-EOF
    #!/bin/bash
    set -euxo pipefail

    # Capture all user-data output
    exec > >(tee -a /var/log/user-data.log) 2>&1

    echo "Starting installation"

    # Install prerequisites
    apt-get update -y
    apt-get install -y apache2 unzip curl

    # Check architecture
    uname -m

    # Download AWS CLI v2
    curl -fSL --retry 5 --retry-delay 5 \
      https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip \
      -o /tmp/awscliv2.zip

    # Extract AWS CLI
    unzip -q /tmp/awscliv2.zip -d /tmp

    # Install AWS CLI
    /tmp/aws/install

    # Verify installation
    /usr/local/bin/aws --version

    # Website
    echo "harish1" > /var/www/html/index.html

    mkdir -p /var/www/html/papa
    echo "papa" > /var/www/html/papa/index.html

    # Start Apache
    systemctl enable apache2
    systemctl start apache2

    echo "User data execution completed"
  EOF

  depends_on = [
    aws_iam_role_policy_attachment.attach,
    aws_nat_gateway.nat,
    aws_route_table_association.private
  ]

  tags = {
    Name = "HARRY1"
  }
}


provider "aws" {
  region = "ap-south-1"

}

resource "aws_vpc" "harishvpc" {
  cidr_block           = "192.168.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true
  tags = {
    Name = "HARISH-VPC1"
  }
}


resource "aws_subnet" "harishsubnet" {
  vpc_id            = aws_vpc.harishvpc.id
  cidr_block        = "192.168.1.0/24"
  availability_zone = "ap-south-1a"

  tags = {
    Name = "Public-Subnet"
  }
}


resource "aws_subnet" "harishsubnet1" {
  vpc_id            = aws_vpc.harishvpc.id
  cidr_block        = "192.168.2.0/24"
  availability_zone = "ap-south-1b"

  tags = {
    Name = "Private-Subnet"
  }
}


resource "aws_internet_gateway" "my_vpc_igw" {
  vpc_id = aws_vpc.harishvpc.id
  tags = {
    Name = "My-VPC-Internet Gateway"
  }
}



resource "aws_route_table" "harishpublic" {
  vpc_id = aws_vpc.harishvpc.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.my_vpc_igw.id
  }

  tags = {
    Name = "PUBLIC"
  }
}



resource "aws_eip" "nat" {
 # domain = "vpc"
}



resource "aws_nat_gateway" "nat" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.harishsubnet.id
}



resource "aws_route_table" "harishprivate" {
  vpc_id = aws_vpc.harishvpc.id
  route {
    cidr_block = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.nat.id
  }

  tags = {
    Name = "Private"
  }
}




resource "aws_route_table_association" "my_vpc_ap-east-1a_public" {
  subnet_id      = aws_subnet.harishsubnet.id
  route_table_id = aws_route_table.harishpublic.id
}




resource "aws_route_table_association" "my_vpc_ap-east-1b_public" {
  subnet_id      = aws_subnet.harishsubnet1.id
  route_table_id = aws_route_table.harishprivate.id
}



resource "aws_security_group" "allow_ssh" {
  name        = "interface-traffic-ssh"
  description = "Allow all ingress and egress traffic including SSH"
  vpc_id      =  aws_vpc.harishvpc.id

  ingress {
    description = "Allow all traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Allow all outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "allow-all-ssh"
  }
}


#############################################################################

resource "aws_instance" "kopal" {
  ami           = "ami-0e35ddab05955cf57"
  instance_type = "t2.micro"
  key_name      = "testkey"
   vpc_security_group_ids = [ "${aws_security_group.allow_ssh.id}" ]
  subnet_id                   = aws_subnet.harishsubnet.id
  associate_public_ip_address = true
  user_data = <<-EOF
              #!/bin/bash
              apt-get update -y
              apt-get install -y apache2
              echo "harish" > /var/www/html/index.html
              mkdir -p /var/www/html/maa
              echo "maa" > /var/www/html/maa/index.html
              systemctl enable apache2
              systemctl start apache2
EOF
  tags = {
    Name = "HARRY"
  }
}

/*
resource "aws_instance" "kopal1" {
  ami           = "ami-0e35ddab05955cf57"
  instance_type = "t2.micro"
  key_name      = "testkey"
  vpc_security_group_ids = [ "${aws_security_group.allow_ssh.id}" ]
  iam_instance_profile = aws_iam_instance_profile.this.name
  subnet_id                   = aws_subnet.harishsubnet1.id
  #associate_public_ip_address = true
  user_data = <<-EOF
              #!/bin/bash
              apt-get update -y
              apt-get install -y apache2 awscli
              echo "harish1" > /var/www/html/index.html
              mkdir -p /var/www/html/papa
              echo "papa" > /var/www/html/papa/index.html
              systemctl enable apache2
              systemctl start apache2
EOF
  tags = {
    Name = "HARRY1"
  }

 depends_on = [ aws_iam_role_policy_attachment.attach ]
}
*/

resource "aws_instance" "kopal1" {
  ami                    = "ami-0e35ddab05955cf57"
  instance_type          = "t2.micro"
  key_name               = "testkey"
  vpc_security_group_ids = [aws_security_group.allow_ssh.id]
  iam_instance_profile   = aws_iam_instance_profile.this.name
  subnet_id              = aws_subnet.harishsubnet1.id
  #associate_public_ip_address = true

  user_data = <<-EOF
              #!/bin/bash
              set -e
              apt-get update -y
              apt-get install -y apache2 unzip curl

              # AWS CLI v2 (official zip installer; t2.micro is x86_64)
              curl -sS "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o /tmp/awscliv2.zip
              unzip -q /tmp/awscliv2.zip -d /tmp
              /tmp/aws/install
              rm -rf /tmp/aws /tmp/awscliv2.zip

              echo "harish1" > /var/www/html/index.html
              mkdir -p /var/www/html/papa
              echo "papa" > /var/www/html/papa/index.html
              systemctl enable apache2
              systemctl start apache2
              EOF

  tags = {
    Name = "HARRY1"
  }

  depends_on = [aws_iam_role_policy_attachment.attach]
}

resource "aws_iam_role" "ec2_role" {
  name = "ec2-s3-role"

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




resource "aws_iam_policy" "s3_policy" {
  name = "ec2-s3-policy"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "s3:ListBucket",
        "s3:GetObject",
        "s3:PutObject",
        "s3:ListAllMyBuckets"
      ]
      Resource = "*"
    }]
  })
}


resource "aws_iam_role_policy_attachment" "attach" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = aws_iam_policy.s3_policy.arn
}

resource "aws_iam_instance_profile" "this" {
  name = "ec2-profile"
  role = aws_iam_role.ec2_role.name
}

###########ONLY ROUTE MATTERS
resource "aws_vpc_endpoint" "s31" {
  vpc_id            = aws_vpc.harishvpc.id
  service_name      = "com.amazonaws.ap-south-1.s3"
  vpc_endpoint_type = "Gateway"

  route_table_ids = [
    aws_route_table.harishprivate.id
  ]
}


###INTERFACE ########################


resource "aws_vpc_endpoint" "s3" {
  #vpc_id             = aws_vpc.this.id
   vpc_id            = aws_vpc.harishvpc.id
  service_name       = "com.amazonaws.ap-south-1.s3"
  vpc_endpoint_type  = "Interface"
  subnet_ids         = [aws_subnet.harishsubnet1.id]
  security_group_ids = [aws_security_group.allow_ssh.id]
   private_dns_enabled = true
}


##################################################################################################################################################


ANOTHER METHOD:


provider "aws" {
  region = "ap-south-1"
}

# =====================================================
# 1. LATEST UBUNTU 24.04 AMI
# =====================================================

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

  filter {
    name   = "root-device-type"
    values = ["ebs"]
  }
}

# =====================================================
# 2. VPC
# =====================================================

resource "aws_vpc" "harishvpc" {
  cidr_block           = "192.168.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "HARISH-VPC1"
  }
}

# =====================================================
# 3. PUBLIC SUBNET - NAT GATEWAY
# =====================================================

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.harishvpc.id
  cidr_block              = "192.168.1.0/24"
  availability_zone       = "ap-south-1a"
  map_public_ip_on_launch = true

  tags = {
    Name = "Public-Subnet"
  }
}

# =====================================================
# 4. PRIVATE SUBNET - EC2
# =====================================================

resource "aws_subnet" "private" {
  vpc_id            = aws_vpc.harishvpc.id
  cidr_block        = "192.168.2.0/24"
  availability_zone = "ap-south-1b"

  map_public_ip_on_launch = false

  tags = {
    Name = "Private-Subnet"
  }
}

# =====================================================
# 5. INTERNET GATEWAY
# =====================================================

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.harishvpc.id

  tags = {
    Name = "HARISH-IGW"
  }
}

# =====================================================
# 6. PUBLIC ROUTE TABLE
# =====================================================

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.harishvpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = {
    Name = "PUBLIC-RT"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# =====================================================
# 7. NAT GATEWAY
# =====================================================

resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "HARISH-NAT-EIP"
  }
}

resource "aws_nat_gateway" "nat" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public.id

  depends_on = [
    aws_internet_gateway.igw
  ]

  tags = {
    Name = "HARISH-NAT-GW"
  }
}

# =====================================================
# 8. PRIVATE ROUTE TABLE
# =====================================================

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.harishvpc.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.nat.id
  }

  tags = {
    Name = "PRIVATE-RT"
  }
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

# =====================================================
# 9. EC2 SECURITY GROUP
# =====================================================

resource "aws_security_group" "ec2_sg" {
  name        = "private-ec2-sg"
  description = "Private EC2 security group"
  vpc_id      = aws_vpc.harishvpc.id

  # HTTPS outbound through NAT and to endpoints
  egress {
    description = "Allow HTTPS outbound"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # HTTP outbound for Ubuntu package repositories
  egress {
    description = "Allow HTTP outbound"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "PRIVATE-EC2-SG"
  }
}

# =====================================================
# 10. SSM ENDPOINT SECURITY GROUP
# =====================================================

resource "aws_security_group" "endpoint_sg" {
  name        = "ssm-endpoint-sg"
  description = "Allow HTTPS from private EC2"
  vpc_id      = aws_vpc.harishvpc.id

  ingress {
    description     = "HTTPS from private EC2"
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

  tags = {
    Name = "SSM-ENDPOINT-SG"
  }
}



# =====================================================
# 11. IAM ROLE
# =====================================================

resource "aws_iam_role" "ec2_role" {
  name = "ec2-ssm-s3-role"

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



# =====================================================
# 12. SSM IAM POLICY
# =====================================================

resource "aws_iam_role_policy_attachment" "ssm_policy" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# =====================================================
# 13. S3 IAM POLICY
# =====================================================

resource "aws_iam_policy" "s3_policy" {
  name = "ec2-s3-policy"

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [{
      Effect = "Allow"

      Action = [
        "s3:ListAllMyBuckets",
        "s3:ListBucket",
        "s3:GetObject",
        "s3:PutObject"
      ]

      Resource = "*"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "s3_attach" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = aws_iam_policy.s3_policy.arn
}

# =====================================================
# 14. INSTANCE PROFILE
# =====================================================

resource "aws_iam_instance_profile" "this" {
  name = "ec2-ssm-profile"
  role = aws_iam_role.ec2_role.name
}


# =====================================================
# 15. SSM VPC ENDPOINT
# =====================================================

resource "aws_vpc_endpoint" "ssm" {
  vpc_id              = aws_vpc.harishvpc.id
  service_name        = "com.amazonaws.ap-south-1.ssm"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.endpoint_sg.id]
  private_dns_enabled = true

  tags = {
    Name = "SSM-ENDPOINT"
  }
}

# =====================================================
# 16. SSMMESSAGES VPC ENDPOINT
# =====================================================

resource "aws_vpc_endpoint" "ssmmessages" {
  vpc_id              = aws_vpc.harishvpc.id
  service_name        = "com.amazonaws.ap-south-1.ssmmessages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.endpoint_sg.id]
  private_dns_enabled = true

  tags = {
    Name = "SSM-MESSAGES-ENDPOINT"
  }
}

# =====================================================
# 17. EC2MESSAGES VPC ENDPOINT
# =====================================================

resource "aws_vpc_endpoint" "ec2messages" {
  vpc_id              = aws_vpc.harishvpc.id
  service_name        = "com.amazonaws.ap-south-1.ec2messages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.endpoint_sg.id]
  private_dns_enabled = true

  tags = {
    Name = "EC2-MESSAGES-ENDPOINT"
  }
}

# =====================================================
# 18. S3 GATEWAY ENDPOINT
# =====================================================

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.harishvpc.id
  service_name      = "com.amazonaws.ap-south-1.s3"
  vpc_endpoint_type = "Gateway"

  route_table_ids = [
    aws_route_table.private.id
  ]

  tags = {
    Name = "S3-GATEWAY-ENDPOINT"
  }
}

# =====================================================
# 19. PRIVATE EC2 INSTANCE
# =====================================================

resource "aws_instance" "kopal1" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t2.micro"
  key_name               = "testkey"
  subnet_id              = aws_subnet.private.id
  vpc_security_group_ids = [aws_security_group.ec2_sg.id]

  iam_instance_profile = aws_iam_instance_profile.this.name

  associate_public_ip_address = false

  user_data = <<-EOF
    #!/bin/bash
    set -euxo pipefail

    exec > >(tee -a /var/log/user-data.log) 2>&1

    # Update Ubuntu
    apt-get update -y

    # Install prerequisites
    apt-get install -y apache2 unzip curl

    # Download AWS CLI v2
    curl -fSL --retry 5 --retry-delay 5 \
      https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip \
      -o /tmp/awscliv2.zip

    # Extract AWS CLI
    unzip -q /tmp/awscliv2.zip -d /tmp

    # Install AWS CLI v2
    /tmp/aws/install

    # Verify AWS CLI
    /usr/local/bin/aws --version

    # Website
    echo "harish1" > /var/www/html/index.html

    mkdir -p /var/www/html/papa
    echo "papa" > /var/www/html/papa/index.html

    # Start Apache
    systemctl enable apache2
    systemctl start apache2

    echo "Installation completed"
  EOF

  depends_on = [
    aws_iam_role_policy_attachment.ssm_policy,
    aws_iam_role_policy_attachment.s3_attach,
    aws_nat_gateway.nat,
    aws_route_table_association.private,
    aws_vpc_endpoint.ssm,
    aws_vpc_endpoint.ssmmessages,
    aws_vpc_endpoint.ec2messages
  ]

  tags = {
    Name = "HARRY1-PRIVATE"
  }
}

# =====================================================
# 20. OUTPUTS
# =====================================================

output "ubuntu_ami_id" {
  value = data.aws_ami.ubuntu.id
}

output "private_ec2_id" {
  value = aws_instance.kopal1.id
}

output "private_ec2_ip" {
  value = aws_instance.kopal1.private_ip
}

output "nat_gateway_ip" {
  value = aws_eip.nat.public_ip
}



###################################################################################################################################################

DYNAMODB ONE:


provider "aws" {
  region = "ap-south-1"
}

# =====================================================
# 1. LATEST UBUNTU 24.04 LTS AMI
# =====================================================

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

  filter {
    name   = "root-device-type"
    values = ["ebs"]
  }
}

# =====================================================
# 2. VPC
# =====================================================

resource "aws_vpc" "harishvpc" {
  cidr_block           = "192.168.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "HARISH-VPC1"
  }
}

# =====================================================
# 3. PUBLIC SUBNET - NAT GATEWAY
# =====================================================

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.harishvpc.id
  cidr_block              = "192.168.1.0/24"
  availability_zone       = "ap-south-1a"
  map_public_ip_on_launch = true

  tags = {
    Name = "Public-Subnet"
  }
}

# =====================================================
# 4. PRIVATE SUBNET - EC2
# =====================================================

resource "aws_subnet" "private" {
  vpc_id            = aws_vpc.harishvpc.id
  cidr_block        = "192.168.2.0/24"
  availability_zone = "ap-south-1b"

  map_public_ip_on_launch = false

  tags = {
    Name = "Private-Subnet"
  }
}

# =====================================================
# 5. INTERNET GATEWAY
# =====================================================

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.harishvpc.id

  tags = {
    Name = "HARISH-IGW"
  }
}

# =====================================================
# 6. PUBLIC ROUTE TABLE
# =====================================================

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.harishvpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = {
    Name = "PUBLIC-RT"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# =====================================================
# 7. NAT GATEWAY
# =====================================================

resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "HARISH-NAT-EIP"
  }
}

resource "aws_nat_gateway" "nat" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public.id

  depends_on = [
    aws_internet_gateway.igw
  ]

  tags = {
    Name = "HARISH-NAT-GW"
  }
}

# =====================================================
# 8. PRIVATE ROUTE TABLE
# =====================================================

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.harishvpc.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.nat.id
  }

  tags = {
    Name = "PRIVATE-RT"
  }
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

# =====================================================
# 9. EC2 SECURITY GROUP
# =====================================================

resource "aws_security_group" "ec2_sg" {
  name        = "private-ec2-sg"
  description = "Private EC2 security group"
  vpc_id      = aws_vpc.harishvpc.id

  egress {
    description = "Allow HTTPS outbound"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Allow HTTP outbound"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "PRIVATE-EC2-SG"
  }
}

# =====================================================
# 10. SSM ENDPOINT SECURITY GROUP
# =====================================================

resource "aws_security_group" "endpoint_sg" {
  name        = "ssm-endpoint-sg"
  description = "Allow HTTPS from private EC2"
  vpc_id      = aws_vpc.harishvpc.id

  ingress {
    description     = "HTTPS from private EC2"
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

  tags = {
    Name = "SSM-ENDPOINT-SG"
  }
}

# =====================================================
# 11. IAM ROLE
# =====================================================

resource "aws_iam_role" "ec2_role" {
  name = "ec2-ssm-s3-dynamodb-role"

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

# =====================================================
# 12. SSM IAM POLICY
# =====================================================

resource "aws_iam_role_policy_attachment" "ssm_policy" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# =====================================================
# 13. S3 IAM POLICY
# =====================================================

resource "aws_iam_policy" "s3_policy" {
  name = "ec2-s3-policy"

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [{
      Effect = "Allow"

      Action = [
        "s3:ListAllMyBuckets",
        "s3:ListBucket",
        "s3:GetObject",
        "s3:PutObject"
      ]

      Resource = "*"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "s3_attach" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = aws_iam_policy.s3_policy.arn
}

# =====================================================
# 14. DYNAMODB TABLE
# =====================================================

resource "aws_dynamodb_table" "harish_table" {
  name         = "harish-table"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "id"

  attribute {
    name = "id"
    type = "S"
  }

  tags = {
    Name        = "HARISH-DYNAMODB"
    Environment = "Dev"
  }
}

# =====================================================
# 15. DYNAMODB IAM POLICY
# =====================================================

resource "aws_iam_policy" "dynamodb_policy" {
  name = "ec2-dynamodb-policy"

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [{
      Effect = "Allow"

      Action = [
        "dynamodb:PutItem",
        "dynamodb:GetItem",
        "dynamodb:UpdateItem",
        "dynamodb:DeleteItem",
        "dynamodb:Query",
        "dynamodb:Scan",
        "dynamodb:DescribeTable"
      ]

      Resource = aws_dynamodb_table.harish_table.arn
    }]
  })
}

resource "aws_iam_role_policy_attachment" "dynamodb_attach" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = aws_iam_policy.dynamodb_policy.arn
}

# =====================================================
# 16. INSTANCE PROFILE
# =====================================================

resource "aws_iam_instance_profile" "this" {
  name = "ec2-ssm-profile"
  role = aws_iam_role.ec2_role.name
}

# =====================================================
# 17. SSM VPC ENDPOINT
# =====================================================

resource "aws_vpc_endpoint" "ssm" {
  vpc_id              = aws_vpc.harishvpc.id
  service_name        = "com.amazonaws.ap-south-1.ssm"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.endpoint_sg.id]
  private_dns_enabled = true

  tags = {
    Name = "SSM-ENDPOINT"
  }
}

# =====================================================
# 18. SSMMESSAGES VPC ENDPOINT
# =====================================================

resource "aws_vpc_endpoint" "ssmmessages" {
  vpc_id              = aws_vpc.harishvpc.id
  service_name        = "com.amazonaws.ap-south-1.ssmmessages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.endpoint_sg.id]
  private_dns_enabled = true

  tags = {
    Name = "SSM-MESSAGES-ENDPOINT"
  }
}

# =====================================================
# 19. EC2MESSAGES VPC ENDPOINT
# =====================================================

resource "aws_vpc_endpoint" "ec2messages" {
  vpc_id              = aws_vpc.harishvpc.id
  service_name        = "com.amazonaws.ap-south-1.ec2messages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.endpoint_sg.id]
  private_dns_enabled = true

  tags = {
    Name = "EC2-MESSAGES-ENDPOINT"
  }
}

# =====================================================
# 20. S3 GATEWAY ENDPOINT
# =====================================================

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.harishvpc.id
  service_name      = "com.amazonaws.ap-south-1.s3"
  vpc_endpoint_type = "Gateway"

  route_table_ids = [
    aws_route_table.private.id
  ]

  tags = {
    Name = "S3-GATEWAY-ENDPOINT"
  }
}

# =====================================================
# 21. DYNAMODB GATEWAY ENDPOINT
# =====================================================

resource "aws_vpc_endpoint" "dynamodb" {
  vpc_id            = aws_vpc.harishvpc.id
  service_name      = "com.amazonaws.ap-south-1.dynamodb"
  vpc_endpoint_type = "Gateway"

  route_table_ids = [
    aws_route_table.private.id
  ]

  tags = {
    Name = "DYNAMODB-GATEWAY-ENDPOINT"
  }
}

# =====================================================
# 22. PRIVATE EC2 INSTANCE
# =====================================================

resource "aws_instance" "kopal1" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t2.micro"
  key_name               = "testkey"
  subnet_id              = aws_subnet.private.id
  vpc_security_group_ids = [aws_security_group.ec2_sg.id]

  iam_instance_profile = aws_iam_instance_profile.this.name

  associate_public_ip_address = false

  user_data = <<-EOF
    #!/bin/bash
    set -euxo pipefail

    exec > >(tee -a /var/log/user-data.log) 2>&1

    # Update Ubuntu
    apt-get update -y

    # Install prerequisites
    apt-get install -y apache2 unzip curl

    # Download AWS CLI v2 using NAT Gateway
    curl -fSL --retry 5 --retry-delay 5 \
      https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip \
      -o /tmp/awscliv2.zip

    # Extract installer
    unzip -q /tmp/awscliv2.zip -d /tmp

    # Install AWS CLI
    /tmp/aws/install

    # Verify AWS CLI
    /usr/local/bin/aws --version

    # Website
    echo "harish1" > /var/www/html/index.html

    mkdir -p /var/www/html/papa
    echo "papa" > /var/www/html/papa/index.html

    # Start Apache
    systemctl enable apache2
    systemctl start apache2

    echo "Installation completed"
  EOF

  depends_on = [
    aws_iam_role_policy_attachment.ssm_policy,
    aws_iam_role_policy_attachment.s3_attach,
    aws_iam_role_policy_attachment.dynamodb_attach,
    aws_nat_gateway.nat,
    aws_route_table_association.private,
    aws_vpc_endpoint.ssm,
    aws_vpc_endpoint.ssmmessages,
    aws_vpc_endpoint.ec2messages,
    aws_vpc_endpoint.s3,
    aws_vpc_endpoint.dynamodb
  ]

  tags = {
    Name = "HARRY1-PRIVATE"
  }
}

# =====================================================
# 23. OUTPUTS
# =====================================================

output "ubuntu_ami_id" {
  value = data.aws_ami.ubuntu.id
}

output "private_ec2_id" {
  value = aws_instance.kopal1.id
}

output "private_ec2_ip" {
  value = aws_instance.kopal1.private_ip
}

output "nat_gateway_ip" {
  value = aws_eip.nat.public_ip
}

output "dynamodb_table_name" {
  value = aws_dynamodb_table.harish_table.name
}

output "dynamodb_table_arn" {
  value = aws_dynamodb_table.harish_table.arn
}


#####TESTING 


aws dynamodb put-item \
  --table-name harish-table \
  --item '{"id":{"S":"1"},"name":{"S":"Harish"}}' \
  --region ap-south-1

aws dynamodb scan \
  --table-name harish-table \
  --region ap-south-1
  
  
  
#333333333333333333333  
