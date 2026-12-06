variable "project_name" {
  description = "Name used to identify Assignment 2 AWS resources"
  type        = string
  default     = "cosc2759-a2-section-a"
}

variable "ssh_public_key_path" {
  description = "Path to the public SSH key used to access the EC2 instance"
  type        = string
  default     = "~/.ssh/cosc2759-a2.pub"
}

variable "ssh_allowed_cidr" {
  description = "Public IPv4 address range allowed to connect through SSH"
  type        = string
}