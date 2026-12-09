# Choose the AWS region where Terraform creates the instance and security group.
variable "AWS_REGION" {
  default = "us-east-1"
}

# Store the supplied Ubuntu 24.04 image IDs for each supported AWS region.
variable "AMIS" {
  type = map(string)
  # Map each region name to its Linux image ID.
  default = {
    us-east-1 = "ami-0d6dd9e8265d48906"
    us-west-2 = "ami-08cf17e3856f70154"
    eu-west-1 = "ami-0445442ed20a2c6f8"
  }
}

# Select an existing public subnet in the configured AWS region.
variable "SUBNET_ID" {
  type = string

  # Require a correctly formatted subnet ID.
  validation {
    condition     = can(regex("^subnet-([0-9a-f]{8}|[0-9a-f]{17})$", var.SUBNET_ID))
    error_message = "Set SUBNET_ID in terraform.tfvars to an existing public subnet in the configured AWS region."
  }
}

# Choose automatic IPv4 detection or provide an explicit source address.
variable "SSH_CIDR" {
  type     = string
  nullable = false

  # Accept auto or one valid IPv4 address with a /32 suffix.
  validation {
    condition     = var.SSH_CIDR == "auto" || (can(cidrnetmask(var.SSH_CIDR)) && endswith(var.SSH_CIDR, "/32"))
    error_message = "Set SSH_CIDR to auto or to a public IPv4 address followed by /32."
  }
}

# Override the default EC2 instance name (builder) in terraform.tfvars.
variable "INSTANCE_NAME" {
  description = "Name shown for the instance in the EC2 console."
  type        = string
  default     = "builder"
  nullable    = false
}

# Provide enough memory for the single-node K3s server and Argo CD.
variable "INSTANCE_TYPE" {
  type    = string
  default = "t3.medium"

  # Reject burstable sizes that leave too little memory for the cluster workloads.
  validation {
    condition     = !can(regex("^t[0-9]+[a-z]*\\.(nano|micro|small)$", var.INSTANCE_TYPE))
    error_message = "Set INSTANCE_TYPE to a compatible x86_64 instance type with at least 2 vCPUs and 4 GiB of RAM, such as t3.medium."
  }
}
