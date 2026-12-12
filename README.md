# AWS Multi-VPC Networking with Transit Gateway (Terraform)

**Infrastructure as code that connects a public VPC and a private VPC through an AWS Transit Gateway, so a private server can be reached only from inside the network.**

![Terraform](https://img.shields.io/badge/Terraform-IaC-7B42BC?logo=terraform&logoColor=white)
![AWS](https://img.shields.io/badge/AWS-VPC%20%7C%20EC2%20%7C%20Transit%20Gateway-FF9900?logo=amazonwebservices&logoColor=white)

## Architecture

```mermaid
flowchart LR
    Internet((Internet)) --> IGW[Internet Gateway]
    subgraph VPC1["VPC 1 · 10.0.0.0/24"]
        IGW --> PUB["Public subnet 10.0.0.0/25<br/>EC2 web server (Apache)"]
    end
    subgraph VPC2["VPC 2 · 10.1.0.0/24"]
        PRIV["Private subnet 10.1.0.0/25<br/>EC2, no public IP"]
    end
    PUB <--> TGW{{AWS Transit Gateway}}
    TGW <--> PRIV
```

| Component | Configuration |
|---|---|
| VPC 1 (public) | `10.0.0.0/24`, public subnet `10.0.0.0/25`, Internet Gateway, public route table |
| VPC 2 (private) | `10.1.0.0/24`, private subnet `10.1.0.0/25`, no internet route |
| Transit Gateway | One attachment per VPC, plus routes in each VPC pointing to the other VPC's CIDR |
| Public security group | HTTP/HTTPS from anywhere; SSH only from `admin_cidr` (off by default) |
| Private security group | SSH and ping allowed only from VPC 1's CIDR |

## Design decisions

- **No hard-coded credentials:** the AWS provider uses the standard credential chain (profile, SSO, environment variables or an IAM role).
- **SSH is closed by default:** it opens only when you set `admin_cidr` to your own IP, for example `203.0.113.10/32`.
- **Portable across Regions:** the Availability Zone and the latest Amazon Linux 2023 AMI are looked up when you deploy, not hard-coded.
- **Subnets calculated from the VPC range:** `cidrsubnet()` works out each subnet, so changing a VPC's CIDR variable updates its subnet too.
- **Private address space:** both VPCs use non-overlapping RFC 1918 ranges.
- **Outputs for verification:** 14 outputs expose the VPC, subnet, security group, instance and Transit Gateway IDs, plus the public server's IP address.

## Usage

Requirements: Terraform CLI, an AWS account and AWS credentials configured locally.

```bash
git clone https://github.com/Slimjoey56/aws-terraform-transit-gateway-vpc.git
cd aws-terraform-transit-gateway-vpc
terraform init
terraform fmt -check
terraform validate
terraform plan
terraform apply
```

Optional `terraform.tfvars` (don't commit it):

```hcl
region     = "eu-west-1"
admin_cidr = "YOUR_PUBLIC_IPV4/32"
```

| Variable | Default | Purpose |
|---|---|---|
| `region` | `eu-west-1` | AWS Region for all resources |
| `first_vpc_cidr` | `10.0.0.0/24` | Public VPC range |
| `second_vpc_cidr` | `10.1.0.0/24` | Private VPC range |
| `admin_cidr` | `null` | Trusted IP for SSH; `null` disables SSH |
| `instance_type` | `t3.micro` | EC2 instance size |
| `key_name` | `null` | Optional EC2 key pair (Session Manager is preferred) |

**Test the connection:** log in to the public instance and `ping` the private instance's private IP (shown in the EC2 console). The traffic goes through the Transit Gateway.

**Clean up:** Transit Gateway attachments are billed by the hour, so destroy the stack when you're done:

```bash
terraform destroy
```

## Project structure

```text
.
├── main.tf          # VPCs, subnets, routing, security groups, EC2, Transit Gateway
├── variables.tf     # input variables with defaults
├── output.tf        # resource IDs and public IP
└── .terraform.lock.hcl
```

## Limitations and next steps

- The private VPC has no internet path, so the private instance's start-up script can't download packages. Adding a NAT gateway or VPC endpoints would fix this.
- Next steps: split the code into reusable `vpc` and `transit-gateway` modules, keep state remotely in S3 with locking, add Session Manager access through an instance profile, and run `terraform validate` and `tflint` in GitHub Actions.

## Author

**Jehosaphat Brobbey Impiani**: AWS Certified Solutions Architect – Associate
[GitHub](https://github.com/Slimjoey56) · [LinkedIn](https://www.linkedin.com/in/jehosaphat-brobbey-impiani-9797b8252/)
