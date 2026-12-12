# Input variables. Defaults give a working demo; override them in a local
# terraform.tfvars file (see terraform.tfvars.example).

variable "project_name" {
  description = "Prefix for resource names and the Project tag."
  type        = string
  default     = "tgw-demo"
}

variable "region" {
  description = "AWS Region for all resources."
  type        = string
  default     = "eu-west-1"
}

variable "first_vpc_cidr" {
  description = "CIDR block for the public VPC."
  type        = string
  default     = "10.0.0.0/24"

  validation {
    condition     = can(cidrhost(var.first_vpc_cidr, 0))
    error_message = "first_vpc_cidr must be a valid IPv4 CIDR block, e.g. 10.0.0.0/24."
  }
}

variable "second_vpc_cidr" {
  description = "CIDR block for the private VPC. Must not overlap with first_vpc_cidr, or routing between the VPCs breaks."
  type        = string
  default     = "10.1.0.0/24"

  validation {
    condition     = can(cidrhost(var.second_vpc_cidr, 0))
    error_message = "second_vpc_cidr must be a valid IPv4 CIDR block, e.g. 10.1.0.0/24."
  }
}

variable "admin_cidr" {
  description = "Your trusted public IPv4 CIDR for SSH, e.g. 203.0.113.10/32. Leave null to keep SSH closed."
  type        = string
  default     = null
  nullable    = true
}

variable "instance_type" {
  description = "EC2 instance type used in both VPCs."
  type        = string
  default     = "t3.micro"
}

variable "key_name" {
  description = "Optional existing EC2 key pair name. Prefer SSM Session Manager where possible."
  type        = string
  default     = null
  nullable    = true
}
