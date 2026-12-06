
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

# Find the Ubuntu 22.04 AMI
data "aws_ami" "ubuntu" {
  most_recent = true

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }

  owners = ["099720109477"]
}

# Default VPC
data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "default-for-az"
    values = ["true"]
  }
}

data "aws_subnet" "default" {
  for_each = toset(data.aws_subnets.default.ids)

  id = each.value
}

locals {
  default_subnets_by_az = {
    for subnet in data.aws_subnet.default :
    subnet.availability_zone => subnet.id...
  }

  alb_subnet_ids = [
    for zone in slice(sort(keys(local.default_subnets_by_az)), 0, 2) :
    sort(local.default_subnets_by_az[zone])[0]
  ]
}

# SSH key for accessing EC2 instances
resource "aws_key_pair" "assignment" {
  key_name   = "${var.project_name}-key"
  public_key = file(pathexpand(var.ssh_public_key_path))

  tags = {
    Name = "${var.project_name}-key"
  }
}

# Separate security groups for each service
resource "aws_security_group" "services" {
  for_each = toset(["frontend", "backend", "database"])

  name        = "${var.project_name}-${each.key}-sg"
  description = "Security group for ${each.key} service"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.project_name}-${each.key}-sg"
  }
}

resource "aws_security_group" "frontend_alb" {
  name        = substr("${replace(var.project_name, "-section-a", "")}-frontend-alb-sg", 0, 63)
  description = "Public HTTP access to the frontend load balancer"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.project_name}-frontend-alb-sg"
  }
}

resource "aws_vpc_security_group_ingress_rule" "frontend_alb_http" {
  security_group_id = aws_security_group.frontend_alb.id
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 8081
  ip_protocol       = "tcp"
  to_port           = 8081
}

resource "aws_vpc_security_group_egress_rule" "frontend_alb" {
  security_group_id = aws_security_group.frontend_alb.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_security_group" "backend_alb" {
  name        = substr("${replace(var.project_name, "-section-a", "")}-backend-alb-sg", 0, 63)
  description = "Private Backend ALB access from Frontend instances"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.project_name}-backend-alb-sg"
  }
}

resource "aws_vpc_security_group_ingress_rule" "backend_alb_from_frontend" {
  security_group_id            = aws_security_group.backend_alb.id
  referenced_security_group_id = aws_security_group.services["frontend"].id
  from_port                    = 8080
  ip_protocol                  = "tcp"
  to_port                      = 8080
}

resource "aws_vpc_security_group_egress_rule" "backend_alb" {
  security_group_id = aws_security_group.backend_alb.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# SSH access for Ansible
resource "aws_vpc_security_group_ingress_rule" "ssh" {
  for_each = aws_security_group.services

  security_group_id = each.value.id
  cidr_ipv4         = var.ssh_allowed_cidr
  from_port         = 22
  ip_protocol       = "tcp"
  to_port           = 22
}

# Frontend traffic is accepted only from the ALB
resource "aws_vpc_security_group_ingress_rule" "frontend_from_alb" {
  security_group_id            = aws_security_group.services["frontend"].id
  referenced_security_group_id = aws_security_group.frontend_alb.id
  from_port                    = 8081
  ip_protocol                  = "tcp"
  to_port                      = 8081
}

resource "aws_lb" "backend" {
  name               = substr("${replace(var.project_name, "-section-a", "")}-backend-alb", 0, 32)
  internal           = true
  load_balancer_type = "application"
  security_groups    = [aws_security_group.backend_alb.id]
  subnets            = local.alb_subnet_ids

  tags = {
    Name = "${var.project_name}-backend-alb"
  }
}

resource "aws_lb_target_group" "backend" {
  name        = substr("${var.project_name}-backend-tg", 0, 32)
  port        = 8080
  protocol    = "HTTP"
  target_type = "instance"
  vpc_id      = data.aws_vpc.default.id

  health_check {
    enabled             = true
    path                = "/status"
    port                = "traffic-port"
    protocol            = "HTTP"
    matcher             = "200"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    interval            = 30
    timeout             = 5
  }

  tags = {
    Name = "${var.project_name}-backend-tg"
  }
}

resource "aws_lb_listener" "backend" {
  load_balancer_arn = aws_lb.backend.arn
  port              = 8080
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.backend.arn
  }
}

resource "aws_lb" "frontend" {
  name               = substr("${replace(var.project_name, "-section-a", "")}-frontend-alb", 0, 32)
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.frontend_alb.id]
  subnets            = local.alb_subnet_ids

  tags = {
    Name = "${var.project_name}-frontend-alb"
  }
}

resource "aws_lb_target_group" "frontend" {
  name        = substr("${var.project_name}-frontend-tg", 0, 32)
  port        = 8081
  protocol    = "HTTP"
  target_type = "instance"
  vpc_id      = data.aws_vpc.default.id

  health_check {
    enabled             = true
    path                = "/status"
    port                = "traffic-port"
    protocol            = "HTTP"
    matcher             = "200"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    interval            = 30
    timeout             = 5
  }

  tags = {
    Name = "${var.project_name}-frontend-tg"
  }
}

resource "aws_lb_listener" "frontend" {
  load_balancer_arn = aws_lb.frontend.arn
  port              = 8081
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.frontend.arn
  }
}

# Allow Backend EC2 to receive traffic only from the private ALB
resource "aws_vpc_security_group_ingress_rule" "backend_from_alb" {
  security_group_id            = aws_security_group.services["backend"].id
  referenced_security_group_id = aws_security_group.backend_alb.id
  from_port                    = 8080
  ip_protocol                  = "tcp"
  to_port                      = 8080
}


# Allow Backend EC2 to connect to PostgreSQL on Database EC2
resource "aws_vpc_security_group_ingress_rule" "backend_to_database" {
  security_group_id            = aws_security_group.services["database"].id
  referenced_security_group_id = aws_security_group.services["backend"].id
  from_port                    = 5432
  ip_protocol                  = "tcp"
  to_port                      = 5432
}

# Allow outbound connections from all EC2 instances
resource "aws_vpc_security_group_egress_rule" "all_outbound" {
  for_each = aws_security_group.services

  security_group_id = each.value.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# Keep the Database EC2 address stable while Backend scales to two instances.
resource "aws_instance" "services" {
  for_each = toset(["database"])

  ami                         = data.aws_ami.ubuntu.id
  instance_type               = "t3.micro"
  key_name                    = aws_key_pair.assignment.key_name
  vpc_security_group_ids      = [aws_security_group.services[each.key].id]
  associate_public_ip_address = true

  tags = {
    Name = "${var.project_name}-${each.key}"
  }
}

resource "aws_instance" "backend" {
  count = 2

  ami                         = data.aws_ami.ubuntu.id
  instance_type               = "t3.micro"
  key_name                    = aws_key_pair.assignment.key_name
  subnet_id                   = local.alb_subnet_ids[count.index]
  vpc_security_group_ids      = [aws_security_group.services["backend"].id]
  associate_public_ip_address = true

  tags = {
    Name = "${var.project_name}-backend-${count.index + 1}"
  }
}

resource "aws_lb_target_group_attachment" "backend" {
  count = length(aws_instance.backend)

  target_group_arn = aws_lb_target_group.backend.arn
  target_id        = aws_instance.backend[count.index].id
  port             = 8080
}

# Create two Frontend EC2 instances in separate Availability Zones.
resource "aws_instance" "frontend" {
  count = 2

  ami                         = data.aws_ami.ubuntu.id
  instance_type               = "t3.micro"
  key_name                    = aws_key_pair.assignment.key_name
  subnet_id                   = local.alb_subnet_ids[count.index]
  vpc_security_group_ids      = [aws_security_group.services["frontend"].id]
  associate_public_ip_address = true

  tags = {
    Name = "${var.project_name}-frontend-${count.index + 1}"
  }
}

resource "aws_lb_target_group_attachment" "frontend" {
  count = length(aws_instance.frontend)

  target_group_arn = aws_lb_target_group.frontend.arn
  target_id        = aws_instance.frontend[count.index].id
  port             = 8081
}
