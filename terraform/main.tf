terraform {
  required_version = ">= 1.5"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.region
}

# ---------------------------------------------------------------------------
# Variables
# ---------------------------------------------------------------------------

variable "region" {
  description = "AWS region. us-west-2 (Oregon) is the cheap, full-featured one nearest Phoenix."
  type        = string
  default     = "us-west-2"
}

variable "my_ip_cidr" {
  description = "Your home public IP in CIDR form, e.g. 70.12.34.56/32. Get it with: curl -s ifconfig.me"
  type        = string
}

variable "ssh_public_key_path" {
  description = "Path to the PUBLIC half of your SSH keypair. Never the private one."
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "project" {
  type    = string
  default = "sre-lab"
}

# ---------------------------------------------------------------------------
# AMI lookup - Canonical's official Ubuntu 24.04 LTS for arm64 (Graviton)
# Looked up dynamically so you always get the current patched image.
# ---------------------------------------------------------------------------

data "aws_ami" "ubuntu_arm64" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd*/ubuntu-noble-24.04-arm64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# ---------------------------------------------------------------------------
# Networking - uses the account's default VPC to keep week 1 simple
# ---------------------------------------------------------------------------

data "aws_vpc" "default" {
  default = true
}

resource "aws_security_group" "prod" {
  name        = "${var.project}-prod"
  description = "Ingress for the SRE lab prod host"
  vpc_id      = data.aws_vpc.default.id

  # SSH restricted to your home IP only. This is the single most
  # important line in the file.
  ingress {
    description = "SSH from home"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.my_ip_cidr]
  }

  # HTTP open to the world - required for Let's Encrypt HTTP-01
  # challenge in week 2.
  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTPS"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # NOTE: Prometheus (9090) and Grafana (3000) are deliberately NOT
  # opened here. In week 5 you'll reach them over an SSH tunnel:
  #   ssh -L 9090:localhost:9090 -L 3000:localhost:3000 ubuntu@<ip>
  # Never expose an unauthenticated Prometheus to the internet.

  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name    = "${var.project}-prod"
    Project = var.project
  }
}

# ---------------------------------------------------------------------------
# Compute
# ---------------------------------------------------------------------------

resource "aws_key_pair" "ops" {
  key_name   = "${var.project}-ops"
  public_key = file(var.ssh_public_key_path)
}

resource "aws_instance" "prod" {
  ami                    = data.aws_ami.ubuntu_arm64.id
  instance_type          = "t4g.small" # 2 vCPU ARM, 2 GB RAM, ~$12/mo
  key_name               = aws_key_pair.ops.key_name
  vpc_security_group_ids = [aws_security_group.prod.id]

  root_block_device {
    volume_size           = 20 # GB, gp3
    volume_type           = "gp3"
    delete_on_termination = true
    encrypted             = true
  }

  # Credit specification: "standard" prevents surprise CPU-credit
  # overage charges when you hammer the box with load tests.
  credit_specification {
    cpu_credits = "standard"
  }

  metadata_options {
    http_tokens = "required" # IMDSv2 only - basic hardening
  }

  tags = {
    Name    = "prod-01"
    Project = var.project
    Role    = "web"
  }
}

resource "aws_eip" "prod" {
  instance = aws_instance.prod.id
  domain   = "vpc"

  tags = {
    Name    = "${var.project}-prod"
    Project = var.project
  }
}

# ---------------------------------------------------------------------------
# Outputs
# ---------------------------------------------------------------------------

output "public_ip" {
  value = aws_eip.prod.public_ip
}

output "ssh_command" {
  value = "ssh ubuntu@${aws_eip.prod.public_ip}"
}

output "ami_id" {
  description = "Record this. When it changes, your base image changed."
  value       = data.aws_ami.ubuntu_arm64.id
}
