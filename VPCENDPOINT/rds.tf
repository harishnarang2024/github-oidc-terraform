
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
    external = {
      source  = "hashicorp/external"
      version = ">= 2.3"
    }
  }
}

provider "aws" {
  region = "ap-south-1"
}

data "aws_caller_identity" "current" {}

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

# ==========================================================
# CONSUMER VPC
# ==========================================================

resource "aws_vpc" "consumer" {
  cidr_block           = "10.10.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "consumer-vpc"
  }
}

resource "aws_internet_gateway" "consumer" {
  vpc_id = aws_vpc.consumer.id

  tags = {
    Name = "consumer-igw"
  }
}

resource "aws_subnet" "consumer_public" {
  vpc_id                  = aws_vpc.consumer.id
  cidr_block              = "10.10.0.0/24"
  availability_zone       = "ap-south-1a"
  map_public_ip_on_launch = true

  tags = {
    Name = "consumer-public"
  }
}

resource "aws_subnet" "consumer_private_a" {
  vpc_id            = aws_vpc.consumer.id
  cidr_block        = "10.10.1.0/24"
  availability_zone = "ap-south-1a"

  tags = {
    Name = "consumer-private-a"
  }
}

resource "aws_subnet" "consumer_private_b" {
  vpc_id            = aws_vpc.consumer.id
  cidr_block        = "10.10.2.0/24"
  availability_zone = "ap-south-1b"

  tags = {
    Name = "consumer-private-b"
  }
}

resource "aws_route_table" "consumer_public" {
  vpc_id = aws_vpc.consumer.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.consumer.id
  }

  tags = {
    Name = "consumer-public-rt"
  }
}

resource "aws_route_table_association" "consumer_public" {
  subnet_id      = aws_subnet.consumer_public.id
  route_table_id = aws_route_table.consumer_public.id
}

resource "aws_eip" "consumer_nat" {
  domain = "vpc"

  depends_on = [aws_internet_gateway.consumer]

  tags = {
    Name = "consumer-nat-eip"
  }
}

resource "aws_nat_gateway" "consumer" {
  allocation_id = aws_eip.consumer_nat.id
  subnet_id     = aws_subnet.consumer_public.id

  depends_on = [aws_internet_gateway.consumer]

  tags = {
    Name = "consumer-nat"
  }
}

resource "aws_route_table" "consumer_private" {
  vpc_id = aws_vpc.consumer.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.consumer.id
  }

  tags = {
    Name = "consumer-private-rt"
  }
}

resource "aws_route_table_association" "consumer_private_a" {
  subnet_id      = aws_subnet.consumer_private_a.id
  route_table_id = aws_route_table.consumer_private.id
}

resource "aws_route_table_association" "consumer_private_b" {
  subnet_id      = aws_subnet.consumer_private_b.id
  route_table_id = aws_route_table.consumer_private.id
}

# ==========================================================
# PRODUCER VPC
# ==========================================================

resource "aws_vpc" "producer" {
  cidr_block           = "10.20.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "producer-vpc"
  }
}

resource "aws_subnet" "producer_private_a" {
  vpc_id            = aws_vpc.producer.id
  cidr_block        = "10.20.1.0/24"
  availability_zone = "ap-south-1a"

  tags = {
    Name = "producer-private-a"
  }
}

resource "aws_subnet" "producer_private_b" {
  vpc_id            = aws_vpc.producer.id
  cidr_block        = "10.20.2.0/24"
  availability_zone = "ap-south-1b"

  tags = {
    Name = "producer-private-b"
  }
}

resource "aws_route_table" "producer_private" {
  vpc_id = aws_vpc.producer.id

  tags = {
    Name = "producer-private-rt"
  }
}

resource "aws_route_table_association" "producer_private_a" {
  subnet_id      = aws_subnet.producer_private_a.id
  route_table_id = aws_route_table.producer_private.id
}

resource "aws_route_table_association" "producer_private_b" {
  subnet_id      = aws_subnet.producer_private_b.id
  route_table_id = aws_route_table.producer_private.id
}

# ==========================================================
# CONSUMER EC2 SECURITY GROUP
# ==========================================================

resource "aws_security_group" "consumer_ec2" {
  name   = "consumer-ec2-sg"
  vpc_id = aws_vpc.consumer.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "consumer-ec2-sg"
  }
}

# ==========================================================
# CONSUMER SSM ENDPOINT SECURITY GROUP
# ==========================================================

resource "aws_security_group" "consumer_ssm" {
  name   = "consumer-ssm-endpoint-sg"
  vpc_id = aws_vpc.consumer.id

  ingress {
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    security_groups = [aws_security_group.consumer_ec2.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "consumer-ssm-endpoint-sg"
  }
}

# ==========================================================
# THREE SSM INTERFACE ENDPOINTS
# ==========================================================

resource "aws_vpc_endpoint" "consumer_ssm" {
  vpc_id              = aws_vpc.consumer.id
  service_name        = "com.amazonaws.ap-south-1.ssm"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.consumer_private_a.id, aws_subnet.consumer_private_b.id]
  security_group_ids  = [aws_security_group.consumer_ssm.id]
  private_dns_enabled = true

  tags = {
    Name = "consumer-ssm"
  }
}

resource "aws_vpc_endpoint" "consumer_ssmmessages" {
  vpc_id              = aws_vpc.consumer.id
  service_name        = "com.amazonaws.ap-south-1.ssmmessages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.consumer_private_a.id, aws_subnet.consumer_private_b.id]
  security_group_ids  = [aws_security_group.consumer_ssm.id]
  private_dns_enabled = true

  tags = {
    Name = "consumer-ssmmessages"
  }
}

resource "aws_vpc_endpoint" "consumer_ec2messages" {
  vpc_id              = aws_vpc.consumer.id
  service_name        = "com.amazonaws.ap-south-1.ec2messages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.consumer_private_a.id, aws_subnet.consumer_private_b.id]
  security_group_ids  = [aws_security_group.consumer_ssm.id]
  private_dns_enabled = true

  tags = {
    Name = "consumer-ec2messages"
  }
}

# ==========================================================
# CONSUMER EC2 IAM ROLE
# ==========================================================

resource "aws_iam_role" "consumer_ec2" {
  name = "consumer-ec2-ssm-role"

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

resource "aws_iam_role_policy_attachment" "consumer_ssm" {
  role       = aws_iam_role.consumer_ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "consumer_ec2" {
  name = "consumer-ec2-profile"
  role = aws_iam_role.consumer_ec2.name
}

# ==========================================================
# PRODUCER NLB SECURITY GROUP
# ==========================================================

resource "aws_security_group" "producer_nlb" {
  name   = "producer-nlb-sg"
  vpc_id = aws_vpc.producer.id

  # PrivateLink traffic does not undergo inbound SG rule evaluation.
  # NLB outbound traffic to RDS is permitted here.
  egress {
    from_port   = 3306
    to_port     = 3306
    protocol    = "tcp"
    cidr_blocks = ["10.20.0.0/16"]
  }

  tags = {
    Name = "producer-nlb-sg"
  }
}

# ==========================================================
# PRODUCER RDS SECURITY GROUP
# ==========================================================

resource "aws_security_group" "producer_rds" {
  name   = "producer-rds-sg"
  vpc_id = aws_vpc.producer.id

  ingress {
    description     = "MySQL from producer NLB"
    from_port       = 3306
    to_port         = 3306
    protocol        = "tcp"
    security_groups = [aws_security_group.producer_nlb.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "producer-rds-sg"
  }
}

# ==========================================================
# PRODUCER RDS MYSQL
# ==========================================================

resource "aws_db_subnet_group" "mysql" {
  name = "producer-mysql-subnet-group"

  subnet_ids = [
    aws_subnet.producer_private_a.id,
    aws_subnet.producer_private_b.id
  ]

  tags = {
    Name = "producer-mysql-subnet-group"
  }
}

resource "aws_db_instance" "mysql" {
  identifier     = "producer-private-mysql"
  engine         = "mysql"
  instance_class = "db.t3.micro"

  allocated_storage     = 20
  max_allocated_storage = 50
  storage_type          = "gp3"
  storage_encrypted     = true

  db_name  = "appdb"
  username = "dbadmin"

  manage_master_user_password = true

  port                   = 3306
  db_subnet_group_name   = aws_db_subnet_group.mysql.name
  vpc_security_group_ids = [aws_security_group.producer_rds.id]

  publicly_accessible = false
  multi_az            = false

  backup_retention_period = 1
  skip_final_snapshot     = true

  tags = {
    Name = "producer-mysql"
  }
}

# ==========================================================
# RESOLVE CURRENT RDS PRIVATE IP
# Terraform runner must have Python 3 and DNS access.
# ==========================================================

data "external" "rds_private_ip" {
  depends_on = [aws_db_instance.mysql]

  program = [
    "python3",
    "-c",
    "import json,socket,sys; print(json.dumps({'ip':socket.gethostbyname(sys.argv[1])}))",
    aws_db_instance.mysql.address
  ]
}

# ==========================================================
# PRODUCER INTERNAL NLB
# ==========================================================

resource "aws_lb" "producer" {
  name               = "producer-mysql-nlb"
  internal           = true
  load_balancer_type = "network"

  subnets = [
    aws_subnet.producer_private_a.id,
    aws_subnet.producer_private_b.id
  ]

  security_groups = [
    aws_security_group.producer_nlb.id
  ]

  enforce_security_group_inbound_rules_on_private_link_traffic = "off"

  enable_cross_zone_load_balancing = true

  tags = {
    Name = "producer-mysql-nlb"
  }
}

resource "aws_lb_target_group" "mysql" {
  name        = "producer-mysql-tg"
  port        = 3306
  protocol    = "TCP"
  vpc_id      = aws_vpc.producer.id
  target_type = "ip"

  health_check {
    protocol = "TCP"
    port     = "traffic-port"
  }

  tags = {
    Name = "producer-mysql-tg"
  }
}

resource "aws_lb_target_group_attachment" "mysql" {
  target_group_arn = aws_lb_target_group.mysql.arn
  target_id        = data.external.rds_private_ip.result.ip
  port             = 3306
}

resource "aws_lb_listener" "mysql" {
  load_balancer_arn = aws_lb.producer.arn
  port              = 3306
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.mysql.arn
  }
}

# ==========================================================
# PRODUCER PRIVATE LINK ENDPOINT SERVICE
# ==========================================================

resource "aws_vpc_endpoint_service" "mysql" {
  acceptance_required        = false
  network_load_balancer_arns = [aws_lb.producer.arn]

  tags = {
    Name = "producer-mysql-service"
  }
}

resource "aws_vpc_endpoint_service_allowed_principal" "consumer" {
  vpc_endpoint_service_id = aws_vpc_endpoint_service.mysql.id
  principal_arn           = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
}

# ==========================================================
# CONSUMER PRIVATELINK ENDPOINT SECURITY GROUP
# ==========================================================

resource "aws_security_group" "consumer_endpoint" {
  name   = "consumer-privatelink-sg"
  vpc_id = aws_vpc.consumer.id

  ingress {
    from_port       = 3306
    to_port         = 3306
    protocol        = "tcp"
    security_groups = [aws_security_group.consumer_ec2.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "consumer-privatelink-sg"
  }
}

# ==========================================================
# CONSUMER PRIVATELINK INTERFACE ENDPOINT
# ==========================================================

resource "aws_vpc_endpoint" "mysql" {
  vpc_id            = aws_vpc.consumer.id
  service_name      = aws_vpc_endpoint_service.mysql.service_name
  vpc_endpoint_type = "Interface"

  subnet_ids = [
    aws_subnet.consumer_private_a.id,
    aws_subnet.consumer_private_b.id
  ]

  security_group_ids = [
    aws_security_group.consumer_endpoint.id
  ]

  private_dns_enabled = false

  depends_on = [
    aws_vpc_endpoint_service_allowed_principal.consumer
  ]

  tags = {
    Name = "consumer-mysql-endpoint"
  }
}

# ==========================================================
# CONSUMER UBUNTU EC2
# NAT GATEWAY INSTALLS MYSQL CLIENT
# ==========================================================

resource "aws_instance" "consumer" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = "t3.micro"
  subnet_id                   = aws_subnet.consumer_private_a.id
  vpc_security_group_ids      = [aws_security_group.consumer_ec2.id]
  iam_instance_profile        = aws_iam_instance_profile.consumer_ec2.name
  associate_public_ip_address = false

  user_data = <<-EOF
    #!/bin/bash
    set -e

    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y mysql-client

    mysql --version
    echo "MySQL client installation completed"
  EOF

  depends_on = [
    aws_nat_gateway.consumer,
    aws_vpc_endpoint.consumer_ssm,
    aws_vpc_endpoint.consumer_ssmmessages,
    aws_vpc_endpoint.consumer_ec2messages,
    aws_vpc_endpoint.mysql,
    aws_iam_role_policy_attachment.consumer_ssm
  ]

  root_block_device {
    volume_type = "gp3"
    volume_size = 20
    encrypted   = true
  }

  tags = {
    Name = "consumer-ubuntu-ec2"
  }
}

# ==========================================================
# OUTPUTS
# ==========================================================

output "consumer_ec2_id" {
  value = aws_instance.consumer.id
}

output "consumer_ec2_private_ip" {
  value = aws_instance.consumer.private_ip
}

output "consumer_nat_gateway_id" {
  value = aws_nat_gateway.consumer.id
}

output "producer_nlb_dns" {
  value = aws_lb.producer.dns_name
}

output "producer_rds_private_ip" {
  value = data.external.rds_private_ip.result.ip
}

output "privatelink_service_name" {
  value = aws_vpc_endpoint_service.mysql.service_name
}

output "consumer_privatelink_dns" {
  value = aws_vpc_endpoint.mysql.dns_entry[0].dns_name
}

output "rds_endpoint" {
  value = aws_db_instance.mysql.address
}

output "rds_port" {
  value = aws_db_instance.mysql.port
}

output "rds_database" {
  value = aws_db_instance.mysql.db_name
}

output "rds_master_secret_arn" {
  value     = aws_db_instance.mysql.master_user_secret[0].secret_arn
  sensitive = true
}
