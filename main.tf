###############################################################################
# Two VPCs connected through an AWS Transit Gateway
#
#   VPC 1 (public)  : web server reachable from the internet
#   VPC 2 (private) : server with no internet route, reachable only from VPC 1
#
# Traffic between the VPCs flows through the Transit Gateway, so the private
# server never needs a public IP address.
###############################################################################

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
  region = var.region
  # Credentials come from the standard AWS credential chain (environment
  # variables, shared config, IAM Identity Center or an attached role), so no
  # secrets are ever written into this configuration.

  # Every resource gets these tags, which makes cost tracking and clean-up easy.
  default_tags {
    tags = {
      Project   = var.project_name
      ManagedBy = "terraform"
    }
  }
}

# -----------------------------------------------------------------------------
# Lookups: resolved at plan time so the config works in any Region
# -----------------------------------------------------------------------------

data "aws_availability_zones" "available" {
  state = "available"
}

# Latest Amazon Linux 2023 AMI, instead of a hard-coded ID that differs per Region.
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

locals {
  # Both subnets share one AZ to keep this demo small; a production network
  # would spread subnets across at least two AZs for resilience.
  availability_zone = data.aws_availability_zones.available.names[0]
  ami_id            = data.aws_ami.amazon_linux.id
}

# -----------------------------------------------------------------------------
# VPC 1: public network with an internet-facing web server
# -----------------------------------------------------------------------------

resource "aws_vpc" "first_vpc" {
  cidr_block           = var.first_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "${var.project_name}-public-vpc" }
}

# The subnet takes the first half of the VPC range (e.g. 10.0.0.0/25), leaving
# the second half free for future subnets.
resource "aws_subnet" "public_subnet_first_vpc" {
  vpc_id                  = aws_vpc.first_vpc.id
  cidr_block              = cidrsubnet(var.first_vpc_cidr, 1, 0)
  availability_zone       = local.availability_zone
  map_public_ip_on_launch = true

  tags = { Name = "${var.project_name}-public-subnet" }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.first_vpc.id

  tags = { Name = "${var.project_name}-igw" }
}

# Default route to the internet. The route to VPC 2 is added further down as a
# separate aws_route, so it can depend on the Transit Gateway attachment.
resource "aws_route_table" "public_rt" {
  vpc_id = aws_vpc.first_vpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = { Name = "${var.project_name}-public-rt" }
}

resource "aws_route_table_association" "public_subnet_association" {
  subnet_id      = aws_subnet.public_subnet_first_vpc.id
  route_table_id = aws_route_table.public_rt.id
}

resource "aws_security_group" "ec2sg" {
  name        = "${var.project_name}-public-ec2-sg"
  description = "Public web server; SSH is restricted to the configured admin CIDR."
  vpc_id      = aws_vpc.first_vpc.id

  # SSH is only opened when admin_cidr is set. The dynamic block produces zero
  # rules when it is null, so the port is closed by default.
  dynamic "ingress" {
    for_each = var.admin_cidr == null ? [] : [var.admin_cidr]
    content {
      description = "SSH from trusted administrator CIDR only"
      from_port   = 22
      to_port     = 22
      protocol    = "tcp"
      cidr_blocks = [ingress.value]
    }
  }

  ingress {
    description = "HTTP from anywhere"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTPS from anywhere"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "All outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.project_name}-public-ec2-sg" }
}

resource "aws_instance" "first_vpc_ec2" {
  ami                         = local.ami_id
  instance_type               = var.instance_type
  key_name                    = var.key_name
  vpc_security_group_ids      = [aws_security_group.ec2sg.id]
  subnet_id                   = aws_subnet.public_subnet_first_vpc.id
  associate_public_ip_address = true

  # Require IMDSv2 tokens, which blocks a common SSRF route to instance credentials.
  metadata_options {
    http_tokens = "required"
  }

  # Install Apache on first boot so the instance answers on port 80.
  user_data = <<-EOF
    #!/bin/bash
    dnf update -y
    dnf install -y httpd
    systemctl enable --now httpd
    echo '<html><h1>Hello from the public VPC</h1></html>' > /var/www/html/index.html
  EOF

  tags = { Name = "${var.project_name}-public-ec2" }
}

# -----------------------------------------------------------------------------
# VPC 2: private network with no internet access
# -----------------------------------------------------------------------------

resource "aws_vpc" "second_vpc" {
  cidr_block           = var.second_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "${var.project_name}-private-vpc" }
}

resource "aws_subnet" "private_subnet_second_vpc" {
  vpc_id            = aws_vpc.second_vpc.id
  cidr_block        = cidrsubnet(var.second_vpc_cidr, 1, 0)
  availability_zone = local.availability_zone

  tags = { Name = "${var.project_name}-private-subnet" }
}

resource "aws_security_group" "privateec2sg" {
  name        = "${var.project_name}-private-ec2-sg"
  description = "Private server; SSH and ping allowed only from the first VPC CIDR."
  vpc_id      = aws_vpc.second_vpc.id

  ingress {
    description = "SSH from the connected first VPC only"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.first_vpc_cidr]
  }

  # For ICMP, from_port/to_port of -1 means "all ICMP types", which allows ping.
  ingress {
    description = "ICMP (ping) from the connected first VPC only"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = [var.first_vpc_cidr]
  }

  egress {
    description = "All outbound traffic (only VPC 1 is routable)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.project_name}-private-ec2-sg" }
}

# No user_data here: the private VPC has no internet route, so a package
# install on boot would fail. Add a NAT gateway or VPC endpoints first if the
# instance needs to download software.
resource "aws_instance" "second_vpc_ec2" {
  ami                         = local.ami_id
  instance_type               = var.instance_type
  key_name                    = var.key_name
  vpc_security_group_ids      = [aws_security_group.privateec2sg.id]
  subnet_id                   = aws_subnet.private_subnet_second_vpc.id
  associate_public_ip_address = false

  metadata_options {
    http_tokens = "required"
  }

  tags = { Name = "${var.project_name}-private-ec2" }
}

# -----------------------------------------------------------------------------
# Transit Gateway: connects the two VPCs
# -----------------------------------------------------------------------------

resource "aws_ec2_transit_gateway" "demo_tg" {
  description = "Transit Gateway connecting the public and private VPCs"

  tags = { Name = "${var.project_name}-tgw" }
}

# Each attachment places a Transit Gateway network interface in the given subnet.
resource "aws_ec2_transit_gateway_vpc_attachment" "first_vpc_tga" {
  transit_gateway_id = aws_ec2_transit_gateway.demo_tg.id
  vpc_id             = aws_vpc.first_vpc.id
  subnet_ids         = [aws_subnet.public_subnet_first_vpc.id]

  tags = { Name = "${var.project_name}-tgw-attach-public" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "second_vpc_tga" {
  transit_gateway_id = aws_ec2_transit_gateway.demo_tg.id
  vpc_id             = aws_vpc.second_vpc.id
  subnet_ids         = [aws_subnet.private_subnet_second_vpc.id]

  tags = { Name = "${var.project_name}-tgw-attach-private" }
}

# Routes in each VPC that send traffic for the other VPC's range to the Transit
# Gateway. depends_on makes sure the attachment exists first; otherwise AWS
# rejects the route.
resource "aws_route" "first_vpc_route_to_second_vpc" {
  route_table_id         = aws_route_table.public_rt.id
  destination_cidr_block = var.second_vpc_cidr
  transit_gateway_id     = aws_ec2_transit_gateway.demo_tg.id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.second_vpc_tga]
}

# VPC 2 has no custom route table, so the route goes into its main route table.
resource "aws_route" "second_vpc_route_to_first_vpc" {
  route_table_id         = aws_vpc.second_vpc.main_route_table_id
  destination_cidr_block = var.first_vpc_cidr
  transit_gateway_id     = aws_ec2_transit_gateway.demo_tg.id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.first_vpc_tga]
}
