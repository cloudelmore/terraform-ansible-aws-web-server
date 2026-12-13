# Terraform and Ansible: Nginx Web Server on AWS

An Nginx web server on AWS, built entirely from code. **Terraform** provisions the infrastructure (an EC2 instance, an S3 bucket, an IAM role, and a security group), then writes the Ansible inventory. **Ansible** configures the server: it installs Nginx, deploys a "Hello, World!" page, and backs the page up to S3 using the instance's IAM role, with no access keys anywhere on the server.

| Tool | Responsibility |
|---|---|
| Terraform | Everything in AWS: network rules, key pair, EC2, Elastic IP, IAM, S3. Also generates `ansible/inventory.ini`. |
| Ansible | Everything on the server: packages, Nginx config, the web page, the S3 backup, and a health check. |

![Hello, World! page served from EC2](docs/images/hello-world.png)

---

## Architecture

![Architecture](docs/images/architecture.png)

```mermaid
flowchart LR
    visitor([Visitor browser]) -->|HTTP :80| eip[Elastic IP]
    admin([Admin workstation<br/>Terraform + Ansible]) -->|SSH :22, admin IP only| eip
    admin -->|AWS APIs| aws

    subgraph aws[AWS us-east-1]
        subgraph vpc[Default VPC, public subnet]
            eip --> sg{{Security group<br/>in: 80 any, 22 admin /32<br/>out: 80, 443}}
            sg --> ec2[EC2 t3.micro, Ubuntu 24.04<br/>Nginx, IMDSv2 required]
        end
        ec2 -->|instance profile| role[IAM role<br/>one bucket only]
        ec2 -->|HTTPS, role credentials| s3[(S3 bucket<br/>private, encrypted, versioned)]
    end
```

**Network:** the instance runs in the account's default VPC. Inbound traffic is limited to HTTP from anywhere and SSH from a single admin IP. Outbound traffic is limited to ports 80 and 443 (package downloads and AWS APIs).

**Identity:** the server gets temporary credentials from its IAM role through the instance metadata service, which is locked to IMDSv2. The role can list, read, and write one S3 bucket and nothing else.

**Handoff:** Terraform is the single source of truth for the server's IP and bucket name. It renders them into the Ansible inventory, so the two tools can't drift apart and nothing is copied by hand.

---

## Results

| What was measured | Result |
|---|---|
| Provision from an empty account (`terraform apply`, 18 resources) | 47 seconds |
| Configure a fresh server (first `ansible-playbook` run) | 48 seconds, 7 changes |
| Second playbook run (idempotency) | `changed=0` |
| Empty account to live page | About 95 seconds |
| HTTP check | `200 OK`, Nginx version hidden, 3 security headers present |
| S3 backup from the server | Uploaded with the instance role, no access keys |
| Code quality | `ansible-lint` passes its strictest `production` profile with 0 failures and 0 warnings. `terraform fmt` and `terraform validate` are clean. |
| Teardown (`terraform destroy`) | 18 resources destroyed |

**Fresh server, first playbook run:**

![First playbook run](docs/images/ansible-first-run.png)

**Second run, nothing to change:**

![Second playbook run, changed=0](docs/images/ansible-second-run.png)

**ansible-lint, production profile:**

![ansible-lint passed](docs/images/ansible-lint-passed.png)

**Response headers and the S3 backup:**

![curl headers and S3 backup](docs/images/curl-headers-and-s3-backup.png)

---

## Repository layout

```
.
├── terraform/
│   ├── versions.tf                 Terraform and provider version pins
│   ├── providers.tf                AWS provider, region, default tags
│   ├── variables.tf                Inputs, with validation on my_ip
│   ├── network.tf                  Default VPC lookup, subnet selection, security group and rules
│   ├── compute.tf                  Ubuntu AMI lookup, key pair, EC2 instance, Elastic IP
│   ├── iam.tf                      EC2 role, least-privilege S3 policy, instance profile
│   ├── storage.tf                  S3 bucket and its security settings
│   ├── inventory.tf                Writes ansible/inventory.ini
│   ├── outputs.tf                  URL, IP, SSH command, bucket name
│   ├── templates/inventory.ini.tftpl
│   ├── terraform.tfvars.example    Copy to terraform.tfvars and set your IP
│   └── .terraform.lock.hcl         Exact provider versions
├── ansible/
│   ├── ansible.cfg                 Inventory path, SSH settings
│   ├── requirements.yml            amazon.aws collection
│   ├── site.yml                    Playbook: wait for the host, then apply the role
│   └── roles/nginx/
│       ├── defaults/main.yml       Site directory, message, backup key
│       ├── tasks/main.yml          Install, configure, deploy, verify, back up
│       ├── handlers/main.yml       Reload Nginx when its config changes
│       └── templates/
│           ├── hello-world.conf.j2 Nginx server block
│           └── index.html.j2       The Hello, World! page
└── docs/images/                    Diagram and screenshots
```

---

## Prerequisites

- An AWS account and an IAM user (not root) with permission to manage EC2, IAM, and S3, configured with `aws configure`
- A Linux shell: Linux, macOS, or WSL on Windows (Ansible does not run natively on Windows)
- Terraform 1.6 or newer
- Ansible, installed as the full package (for example `pipx install --include-deps ansible`)
- AWS CLI v2 and Git
- Region: `us-east-1` by default (change `region` in `terraform.tfvars` to use another)

> **Cost:** a t3.micro and its public IPv4 address cost roughly $0.015 per hour (about $0.37 per day), and the S3 usage is a few cents at most. Destroy the stack when you're done (see [Teardown](#teardown)).

> **WSL note:** keep the project inside the Linux file system (for example `~/projects`), not under `/mnt/c`. Files on the Windows drive appear world-writable to Linux, so SSH rejects the private key and Ansible ignores `ansible.cfg` there.

---

## Setup and deployment

### 1. Clone and create an SSH key

```bash
git clone https://github.com/cloudelmore/terraform-ansible-aws-web-server.git
cd terraform-ansible-aws-web-server

# The private key stays on your machine. Terraform uploads only the .pub file.
ssh-keygen -t ed25519 -f ~/.ssh/web-server-key -C "terraform-ansible-web-server"
```

If you set a passphrase (recommended), load the key into ssh-agent so Ansible can use it:

```bash
eval "$(ssh-agent -s)"
ssh-add ~/.ssh/web-server-key
```

### 2. Set your IP

```bash
# Writes terraform/terraform.tfvars in the same format as terraform.tfvars.example
echo "my_ip = \"$(curl -s https://checkip.amazonaws.com)/32\"" > terraform/terraform.tfvars
```

`terraform.tfvars` is git-ignored. Only this address will be allowed to SSH to the server.

### 3. Provision with Terraform

```bash
cd terraform
terraform init
terraform plan        # 18 to add
terraform apply
terraform output
cd ..
```

![Terraform apply](docs/images/terraform-apply.png)

Terraform also writes `ansible/inventory.ini` with the server's IP, the key path, and the bucket name.

### 4. Configure with Ansible

```bash
cd ansible
ansible-galaxy collection install -r requirements.yml
ansible web -m ping
ansible-playbook site.yml
```

![Ansible ping](docs/images/ansible-ping.png)

### 5. Open the site

```bash
terraform -chdir=../terraform output -raw website_url
curl -I "$(terraform -chdir=../terraform output -raw website_url)"
```

---

## How the Terraform works

| File | What it builds | Notes |
|---|---|---|
| `versions.tf` | Version pins | `aws ~> 6.0` allows fixes but never a breaking major version. The `local` provider writes the inventory. |
| `providers.tf` | AWS provider | `default_tags` tags every resource with `Project` and `ManagedBy`, which helps with cost tracking and cleanup. |
| `variables.tf` | Inputs | `my_ip` has no default, so Terraform refuses to run without it, and a `validation` block rejects anything wider than a single `/32` address. |
| `network.tf` | Security group, 2 inbound and 2 outbound rules, subnet selection | Uses the standalone `aws_vpc_security_group_*_rule` resources, so each rule has its own ID and description. Asks AWS which Availability Zones offer the instance type before picking a subnet (`us-east-1e` has no t3). |
| `compute.tf` | AMI lookup, key pair, EC2 instance, Elastic IP | The AMI is the newest Ubuntu 24.04 image from Canonical's account ID, never a lookalike. IMDSv2 is required with a hop limit of 1. The root volume is encrypted gp3. `ignore_changes = [ami]` stops a new Ubuntu release from replacing a running server. |
| `iam.tf` | Role, inline policy, instance profile | The trust policy lets only EC2 assume the role. Permissions are written with `aws_iam_policy_document`, so Terraform checks them and references the bucket ARN directly. |
| `storage.tf` | Bucket, public access block, ownership controls, encryption, versioning, bucket policy | `bucket_prefix` makes the name globally unique. The bucket policy denies any request not made over HTTPS. |
| `inventory.tf` | `ansible/inventory.ini` | Rendered from `templates/inventory.ini.tftpl` with `templatefile()`. |
| `outputs.tf` | Outputs | Website URL, IP, ready-to-run SSH command, bucket name. |

![EC2 instance details: IAM role attached, IMDSv2 required](docs/images/ec2-instance-details.png)

![Security group rules](docs/images/security-group-rules.png)

---

## How the Ansible works

`site.yml` targets the `web` group and applies one role, `nginx`. Before the role runs, two `pre_tasks` handle a brand-new instance: `wait_for_connection` waits until SSH is up, and `cloud-init status --wait` waits for Ubuntu's first-boot setup, which can hold the apt lock. Facts are gathered only after that.

| Task (in order) | Module | Why |
|---|---|---|
| Install Nginx and the Python AWS SDK | `ansible.builtin.apt` | `cache_valid_time: 3600` skips `apt update` on reruns within the hour |
| Create the site directory | `ansible.builtin.file` | Owned by root. Nginx only needs to read the files. |
| Deploy the Hello, World page | `ansible.builtin.template` | `index.html.j2`, message set in `defaults/main.yml` |
| Deploy the Nginx site configuration | `ansible.builtin.template` | Notifies the reload handler |
| Disable the default site, enable ours | `ansible.builtin.file` | Removes the `default` symlink, links `hello-world.conf` |
| Validate the Nginx configuration | `ansible.builtin.command` | `nginx -t` on every run. `changed_when: false`, since a check changes nothing. |
| Ensure Nginx is running and enabled | `ansible.builtin.service` | Also starts on boot |
| Apply any pending reload | `meta: flush_handlers` | Reloads before the health check, so the new config is what gets tested |
| Check the page is served | `ansible.builtin.uri` | Fails the play if the page doesn't contain the expected message |
| Back up the page to S3 | `amazon.aws.s3_object` | Runs on the server with the instance role's credentials. Uploads only when the file differs. |

The handler uses `reloaded`, not `restarted`, so config changes apply without dropping connections. Every module uses its fully qualified name (`ansible.builtin.apt`, not `apt`), and every role variable is prefixed with `nginx_` so it can't collide with variables from other roles or the inventory.

The Nginx server block hides the version number (`server_tokens off`) and adds `X-Content-Type-Options`, `X-Frame-Options`, and `Referrer-Policy` headers.

---

## Security choices

- **SSH from one address only.** The security group allows port 22 from a single `/32`, enforced by input validation, and the private key never leaves the workstation.
- **Locked-down outbound traffic.** Terraform removes AWS's default allow-all egress rule. The server can only reach ports 80 and 443.
- **No access keys on the server.** The S3 backup uses the instance role's short-lived credentials from the metadata service. IMDSv2 with a hop limit of 1 protects those credentials from SSRF-style attacks.
- **Least-privilege IAM.** `s3:ListBucket` on the bucket, and `s3:GetObject`, `s3:GetObjectTagging`, and `s3:PutObject` on its objects. Nothing else, and no delete.
- **Private, encrypted bucket.** All four public access blocks on, ACLs disabled, SSE-S3 encryption, versioning, and a policy that rejects non-HTTPS requests.
- **Encrypted disk.** The EC2 root volume is encrypted.
- **Hardened web server.** Root-owned site files, hidden Nginx version, and basic security headers.
- **Host key checking stays on.** `StrictHostKeyChecking=accept-new` trusts a new server once and rejects a changed fingerprint.
- **No secrets in Git.** `terraform.tfvars`, state files, the generated inventory, and key files are all git-ignored.

![IAM role policy: one bucket only](docs/images/iam-role-policy.png)

![S3: block all public access and the HTTPS-only bucket policy](docs/images/s3-block-public-access.png)

![S3 default encryption](docs/images/s3-encryption.png)

---

## Troubleshooting notes

Problems hit while building this, and how each was fixed:

| Symptom | Cause | Fix |
|---|---|---|
| Ansible: `ssh_askpass: No such file or directory` then `Permission denied (publickey)` | The SSH key has a passphrase, and Ansible can't type it | Load the key into ssh-agent with `ssh-add`. This keeps the passphrase rather than removing it. |
| S3 backup task: `AccessDenied ... s3:GetObjectTagging` | After uploading, the `s3_object` module reads the object's tags, and the role only allowed list, get, and put | Added only `s3:GetObjectTagging`, scoped to the bucket's objects, instead of widening to `s3:*` |
| Fixing the IAM policy with `sed -i` changed nothing, and the next run failed the same way | The pattern didn't match the file's spacing, and `sed` stays silent when nothing matches | Used a pattern that ignores spacing, then confirmed with `grep` before applying. Always check a `sed -i` with `grep` or `git diff`. |
| `ansible-lint`: `syntax-check[unknown-module]` for `amazon.aws.s3_object` | ansible-lint was installed with pipx into its own environment, which has only ansible-core and can't see the collections bundled with the full Ansible package | Installed the collection into `~/.ansible/collections`, where every Ansible install looks |
| `ansible-lint`: `var-naming[no-role-prefix]` | Role variables like `site_root` share one namespace with every other role and the inventory, so generic names can collide | Prefixed every role variable with `nginx_`. The next playbook run reported `changed=0`, confirming the refactor changed nothing on the server. |
| Pasted commands ran in PowerShell: `The token '&&' is not a valid statement separator` | The terminal was still in PowerShell, not the Linux shell | Run `wsl -d <distro>` first. Nothing had executed, since PowerShell rejects the whole block. |

---

## Teardown

```bash
cd terraform
terraform destroy
```

All 18 resources are removed, including the S3 bucket and its backup (`force_destroy = true`).

![Terraform destroy](docs/images/terraform-destroy.png)

---

## Known issues and next steps

- **HTTPS:** add a domain, a TLS certificate (for example Let's Encrypt with certbot, or ACM behind a load balancer), and redirect port 80 to 443
- **Remote Terraform state:** an S3 backend with state locking, for team use
- **boto3 version warning:** Ubuntu 24.04's packaged boto3 is older than the newest `amazon.aws` collection is tested against. The backup works, but the module prints a warning. A Python virtual environment on the server with a current boto3 would remove it.
- **`force_destroy` on the bucket:** convenient for a demo stack. In production, leave it off so a bucket that holds data can't be deleted by accident.
- **SSM Session Manager instead of SSH:** would remove port 22 entirely, with Ansible connecting over SSM
- **CI:** run `terraform fmt -check`, `terraform validate`, and `ansible-lint` on every push with GitHub Actions
