# Look up the public IPv4 address of the Terraform runner in automatic mode.
data "http" "public_ip" {
  count              = var.SSH_CIDR == "auto" ? 1 : 0
  url                = "https://checkip.amazonaws.com"
  request_timeout_ms = 10000

  # Stop planning if the lookup does not return a usable IPv4 address.
  lifecycle {
    # Check both the HTTP status and the address in the response body.
    postcondition {
      condition     = self.status_code == 200 && can(cidrnetmask("${trimspace(self.response_body)}/32"))
      error_message = "Could not detect a public IPv4 address. Set SSH_CIDR to your public IPv4 address followed by /32, or try again."
    }
  }
}

# Resolve a single source CIDR for both inbound rules.
locals {
  ssh_cidr = var.SSH_CIDR == "auto" ? "${trimspace(data.http.public_ip[0].response_body)}/32" : var.SSH_CIDR
}

# Look up the existing subnet and its VPC in the configured AWS region.
data "aws_subnet" "selected" {
  id = var.SUBNET_ID
}

# Create the instance firewall rules inside the selected subnet's VPC.
resource "aws_security_group" "web" {
  name_prefix = "remote-exec-web-"
  description = "SSH and application access"
  vpc_id      = data.aws_subnet.selected.vpc_id

  # Allow SSH connections on TCP port 22 only from the resolved public IP.
  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [local.ssh_cidr]
  }

  # Allow a future Python application on TCP port 5001 only from that same IP.
  ingress {
    description = "Python application"
    from_port   = 5001
    to_port     = 5001
    protocol    = "tcp"
    cidr_blocks = [local.ssh_cidr]
  }

  # Allow outbound IPv4 traffic for package downloads, updates and container images.
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
