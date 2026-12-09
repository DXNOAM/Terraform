# Terraform EC2, K3s and Argo CD

By default, Terraform creates an Ubuntu 24.04 EC2 instance named `builder` in `us-east-1`. It uses the existing public subnet selected by `SUBNET_ID` and creates a security group in that subnet's VPC. After the instance is reachable over SSH, Terraform installs a single-node K3s cluster, Helm, and Argo CD. K3s runs containers with its bundled containerd runtime. An SSH tunnel reaches the Argo CD interface through a Traefik-managed Ingress.

## Prerequisites

- Terraform 1.5 or later, below version 2.0, and OpenSSH.
- Bash on Linux/WSL or Git Bash on Windows for the `.sh` scripts.
- Valid AWS credentials with permission to manage EC2, key pairs and security groups and to read the subnet (`ec2:DescribeSubnets`).
- Internet access from your Terraform terminal for provider downloads and public IP lookup, and from the EC2 instance for installation downloads, Helm charts and container images.

Run local commands from this project folder. Run Terraform in the same terminal where you set your AWS credentials. PowerShell examples require version 7.1 or later.

## Assignment coverage

| Requirement | Implementation | Evidence after deployment |
| --- | --- | --- |
| Linux EC2 named `builder` in `us-east-1` | `resources.tf`, `vars.tf`, `provider.tf` | EC2 instance details show the default name `builder` and the selected `INSTANCE_TYPE` |
| Existing VPC and a public subnet | `SUBNET_ID` in `terraform.tfvars`, subnet lookup in `security.tf`, public IP enabled in `resources.tf` | Shared VPC and a default route to an Internet Gateway |
| Local SSH key pair and public key registered in AWS | `generate_ssh_key.sh`, `resources.tf` | Successful SSH login with the local private key |
| TCP 22 and 5001 from the student's IP; all IPv4 outbound traffic | `security.tf` | Security group inbound and outbound rules |
| Public IP, SSH command, private key path, security group ID and key name | Outputs in `resources.tf`, with the private key path marked sensitive | `terraform output` displays the other values and redacts the private key path |
| Automatic K3s, Helm and Argo CD installation through `remote-exec` | `terraform_data.gitops_setup` in `resources.tf`, `user-data.sh` | `Ready` Kubernetes node, deployed Helm release and running Argo CD pods |
| Successful Terraform plan and apply | Commands below | Saved output or screenshots |

## Files to publish on GitHub

Commit the `.tf` source files, the two `.sh` scripts, `README.md`, `terraform.tfvars.example`, `.gitignore` and `.terraform.lock.hcl`. The lock file pins the selected provider versions.

Keep `terraform.tfvars`, `ssh/`, state files, state backups and saved plans (`*.tfplan`) local; `.gitignore` excludes them. `.terraform/` is a generated provider cache that `terraform init` can recreate; it is also ignored. Keep your current state and its backup while resources exist so Terraform can manage them.

## 1. Set your values

Create your local `terraform.tfvars` from the committed `terraform.tfvars.example` template. These commands preserve an existing `terraform.tfvars`.

In **Bash, WSL or Git Bash**:

```bash
# Copy the template only when local configuration does not already exist.
if [ ! -f terraform.tfvars ]; then
  cp terraform.tfvars.example terraform.tfvars
fi
```

In **PowerShell**:

```powershell
# Copy the template only when local configuration does not already exist.
if (-not (Test-Path terraform.tfvars)) {
  Copy-Item terraform.tfvars.example terraform.tfvars
}
```

Commit `terraform.tfvars.example` to GitHub so readers can see the required settings. Keep your local `terraform.tfvars` ignored. Fill in `SUBNET_ID` and choose the `SSH_CIDR` mode below. If you already have a `terraform.tfvars` from before the subnet lookup was added, remove the `VPC_ID` assignment and keep your existing `SUBNET_ID`.

Edit `terraform.tfvars` with these values.

- Set `SUBNET_ID` to an existing public subnet in the configured `AWS_REGION` (`us-east-1` by default in `vars.tf`). Check its route table for a `0.0.0.0/0` route to an Internet Gateway (`igw-...`).
- Set `SSH_CIDR` to `"auto"` to detect the public IPv4 address, or enter a specific IPv4 address followed by `/32`.
- The EC2 `Name` tag defaults to `builder`. To use a different name, add `INSTANCE_NAME = "builder-dev"` to `terraform.tfvars` and replace `builder-dev` with your chosen name.
- Set `INSTANCE_TYPE` for your AWS plan. The Terraform default is `t3.medium` with 2 vCPUs and 4 GiB of memory. For Free Tier, check `c7i-flex.large` below. For other sizes, match the architecture of the configured Ubuntu AMI and allow at least 2 vCPUs and 4 GiB for the lab. [AWS T3 specifications](https://aws.amazon.com/ec2/instance-types/t3/) [K3s requirements](https://docs.k3s.io/installation/requirements#hardware)

With `SSH_CIDR = "auto"`, Terraform uses the HTTP provider to query `https://checkip.amazonaws.com` during planning. It adds `/32` to the detected address and uses the result for inbound TCP ports 22 and 5001. The service sees the public IP of the machine or runner executing Terraform. If you connect from a different network, set `SSH_CIDR` to the public IPv4 address of that network with `/32`.

To use a different VPC, set `SUBNET_ID` to a public subnet in that VPC. A subnet change can replace existing resources. Review `terraform plan` before applying.

Terraform automatically loads `terraform.tfvars` for the root module. `vars.tf` declares the variables, their types, defaults and validation rules; `terraform.tfvars` supplies your local values. Use Terraform assignment syntax with double-quoted strings. Normal `terraform plan` and `terraform apply` commands load the values without extra flags.

### Use AWS Free Tier

`c7i-flex.large` provides 2 vCPUs and 4 GiB of memory and appears on AWS's Free Tier eligibility list. Before deploying, confirm that it is marked **Free tier eligible** in your EC2 console, that it is available in your subnet's Availability Zone, and that your Free Tier credits are active. Then set this value in your local `terraform.tfvars`. [AWS Free Tier eligibility](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/ec2-free-tier-usage.html) [AWS C7i-flex specifications](https://aws.amazon.com/ec2/instance-types/c7i/)

```hcl
INSTANCE_TYPE = "c7i-flex.large"
```

`t3.micro` has 1 GiB of memory. The K3s server alone requires at least 2 GB before workloads such as Argo CD, so this configuration rejects `t3.micro`. If `t3.micro` is the only instance available within your budget, use a separate checkout of the original Docker deployment on AWS and run the Kubernetes and Argo CD demo locally. [Original Docker deployment](https://github.com/DXNOAM/Terraform/tree/f0e8feb3457ab20c01a9ee73ee4d54c01191df39) [K3s hardware requirements](https://docs.k3s.io/installation/requirements#hardware)

### Configure AWS credentials

AWS credentials are configured separately from `terraform.tfvars`.

Choose the credential commands for your terminal. In **Bash, WSL or Git Bash**:

```bash
# Read the course credentials without placing secret values in command history.
read -r -p 'AWS access key ID: ' AWS_ACCESS_KEY_ID
read -r -s -p 'AWS secret access key: ' AWS_SECRET_ACCESS_KEY
printf '\n'
read -r -s -p 'AWS session token, if provided: ' AWS_SESSION_TOKEN
printf '\n'

# Make these credentials available to Terraform in this terminal.
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
```

In **PowerShell 7.1 or later**:

```powershell
# Set the course credentials for this terminal session.
$env:AWS_ACCESS_KEY_ID = Read-Host 'AWS access key ID'
$env:AWS_SECRET_ACCESS_KEY = Read-Host 'AWS secret access key' -MaskInput
$env:AWS_SESSION_TOKEN = Read-Host 'AWS session token, if provided' -MaskInput
```

Temporary credentials require the session token. Leave it empty only if none was provided. Do not put credentials in project files. Repeat this step when opening a new terminal or when temporary credentials expire.

## 2. Prepare the SSH key

In Bash, WSL or Git Bash, from this folder:

```bash
# Create the SSH key pair or reuse the existing local keys.
bash generate_ssh_key.sh
```

The script creates `ssh/terraform-key` and `ssh/terraform-key.pub`. It reuses an existing private key and restores its public key if missing. New keys have an empty passphrase for automated SSH, with access restricted to your user. Terraform registers only the public key with AWS and uses the private key for the SSH connection.

## 3. Deploy or upgrade

For an existing deployment, keep the original Terraform state, SSH key pair, region and subnet. Change the old `t3.micro` setting in your local `terraform.tfvars` to an instance type sized for K3s and Argo CD. Use `c7i-flex.large` if your Free Tier plan and Availability Zone support it. Terraform runs the new `terraform_data.gitops_setup` step over SSH on the existing instance. For an in-place type change, EC2 stops and starts the instance and can assign a new public IP. Review the plan for any proposed EC2 replacement before applying. [AWS EC2 stop and start documentation](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/Stop_Start.html)

In your terminal with AWS credentials, from this folder:

```bash
# Download the required Terraform providers.
terraform init
# Check configuration syntax and consistency.
terraform validate
# Review the proposed infrastructure changes.
terraform plan
# Create or update resources and wait for K3s and Argo CD to become ready.
terraform apply
# Display the outputs with the private key path redacted.
terraform output
```

Review the plan before typing `yes`. Terraform runs `user-data.sh` as root over SSH from `terraform_data.gitops_setup`. The script waits for cloud-init, starts K3s with the bundled Traefik controller, and uses Helm to install Argo CD and its Ingress in the `argocd` namespace. ServiceLB stays disabled and Traefik uses an internal `ClusterIP` Service. Installation or readiness errors fail `apply`. [K3s networking services](https://docs.k3s.io/networking/networking-services#traefik-ingress-controller)

The setup pins K3s `v1.36.7+k3s1`, Helm `v4.3.2`, and chart `10.20.4` for Argo CD `v3.6.4`. [K3s release](https://github.com/k3s-io/k3s/releases/tag/v1.36.7%2Bk3s1) [Helm release](https://github.com/helm/helm/releases/tag/v4.3.2) [Argo CD chart release](https://github.com/argoproj/argo-helm/releases/tag/argo-cd-10.20.4)

To display the local path to your private SSH key, run `terraform output -raw ssh_private_key_path`.

If SSH times out, check `SSH_CIDR`, the public subnet route and any network firewall. If installation fails, fix the reported error, review `terraform plan`, and run `terraform apply` again to retry the setup step. Terraform also reruns setup when the instance is replaced or the script changes.

## 4. Verify and collect evidence

In the AWS console, select the deployment region, open **EC2 > Instances**, and select the instance with the name configured by `INSTANCE_NAME`. Verify these settings.

- Instance state is `Running` and status checks have passed.
- Instance type matches the configured value, the instance uses the subnet selected by `SUBNET_ID`, and a public IPv4 address is assigned.
- The attached security group allows inbound TCP 22 and 5001 from the `/32` selected by `SSH_CIDR`, and all IPv4 outbound traffic.

From the local project folder, print the SSH command.

```bash
# Print the command to connect using this project's private key.
terraform output -raw connection-string
```

Copy and run the displayed command. On the Ubuntu instance, check the service, node and Argo CD release.

```bash
systemctl is-active k3s
k3s --version
sudo k3s kubectl get nodes -o wide
helm version --short
sudo /usr/local/bin/helm list -n argocd --kubeconfig /etc/rancher/k3s/k3s.yaml
sudo k3s kubectl -n argocd get pods,svc
sudo k3s kubectl -n kube-system get deployment/traefik svc/traefik
sudo k3s kubectl -n argocd get ingress
```

Expect `active`, one Kubernetes node named `builder` marked `Ready`, an Argo CD release marked `deployed`, and ready Argo CD and Traefik workloads. The `argocd-server` and `traefik` Services use `ClusterIP`. The Argo CD Ingress uses the `traefik` class and the host `localhost`. Its `ADDRESS` column may be empty with this internal setup. Port 5001 is reserved for the assignment's future Python application.

Save screenshots or logs of plan/apply, SSH access, the Kubernetes and Argo CD checks, instance details, security group rules and Terraform outputs. Keep passwords, private keys, AWS credentials and state files out of your submission.

## 5. Sign in to Argo CD

On the EC2 instance, retrieve the initial password for the `admin` account. Keep it out of logs and screenshots.

```bash
sudo k3s kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 --decode
printf '\n'
```

In a separate terminal on your computer, run the SSH tunnel from the project folder. Replace `PUBLIC_IP` with the result of `terraform output -raw ip`. The tunnel forwards your browser's HTTPS traffic to Traefik, which routes requests for `localhost` to Argo CD over HTTP within the cluster.

```bash
ssh -i ssh/terraform-key -o ExitOnForwardFailure=yes -L 127.0.0.1:8443:127.0.0.1:8443 ubuntu@PUBLIC_IP "sudo k3s kubectl -n kube-system port-forward --address 127.0.0.1 svc/traefik 8443:443"
```

Keep the tunnel open and visit [https://localhost:8443](https://localhost:8443) in your browser. Traefik's default self-signed certificate may trigger a browser warning for this local URL. Sign in as `admin` with the initial password, then change it. Press `Ctrl+C` in the tunnel terminal to close the connection. [Traefik TLS certificates](https://doc.traefik.io/traefik/reference/routing-configuration/http/tls/tls-certificates/) [Argo CD getting started guide](https://argo-cd.readthedocs.io/en/release-3.6/getting_started/)

## 6. Remove the resources

Keep the state files and SSH keys while the AWS resources exist. In the same project folder, with valid AWS credentials:

```bash
# Review and delete the AWS resources managed by this project.
terraform destroy
```

Review the destroy plan and type `yes`. Terminating the EC2 instance removes the K3s cluster and its local data. Verify in the AWS console that the instance has terminated.
