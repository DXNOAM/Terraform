# Create the builder EC2 instance with its network, SSH key and security group.
resource "aws_instance" "example" {
  # Use the selected subnet and its VPC's security group.
  ami                         = var.AMIS[var.AWS_REGION]
  instance_type               = var.INSTANCE_TYPE
  subnet_id                   = data.aws_subnet.selected.id
  associate_public_ip_address = true
  key_name                    = aws_key_pair.example.key_name
  vpc_security_group_ids      = [aws_security_group.web.id]

  # Display builder as the instance name in the AWS console.
  tags = {
    Name = "builder"
  }
}

locals {
  # Send Unix line endings even when Git checks out the script on Windows.
  gitops_setup_script = replace(file("${path.module}/user-data.sh"), "\r\n", "\n")
}

# Run cluster setup independently so it can be retried without replacing EC2.
resource "terraform_data" "gitops_setup" {
  triggers_replace = {
    instance_id   = aws_instance.example.id
    script_sha256 = sha256(local.gitops_setup_script)
  }

  # Connect as ubuntu over SSH using the local private key for remote setup.
  connection {
    type        = "ssh"
    user        = "ubuntu"
    private_key = sensitive(file("${path.module}/ssh/terraform-key"))
    host        = aws_instance.example.public_ip
    agent       = false
    timeout     = "15m"
  }

  # Install and verify K3s, Helm and Argo CD on the instance.
  provisioner "remote-exec" {
    inline = ["sudo bash -e <<'GITOPS_SETUP'\n${local.gitops_setup_script}\nGITOPS_SETUP"]
  }
}

# Register the local public key with EC2; keep the private key on this computer.
resource "aws_key_pair" "example" {
  key_name_prefix = "deployer-key-"
  public_key      = file("${path.module}/ssh/terraform-key.pub")
}

# Print the instance public IP after deployment.
output "ip" {
  value = aws_instance.example.public_ip
}

# Print the SSH command used to connect to the instance.
output "connection-string" {
  value = "ssh -i ssh/terraform-key ubuntu@${aws_instance.example.public_ip}"
}

# Hide the local private key path in the default Terraform output.
output "ssh_private_key_path" {
  description = "Absolute path to the local private SSH key."
  value       = abspath("${path.module}/ssh/terraform-key")
  sensitive   = true
}

# Print the security group ID for inspection in the AWS console.
output "security_group_id" {
  value = aws_security_group.web.id
}

# Print the name of the public key pair registered in AWS.
output "ssh_key_name" {
  value = aws_key_pair.example.key_name
}
