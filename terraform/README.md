# AWS infrastructure

This Terraform root module provisions the AWS foundation for Gym classes. It creates one k3s server in a public subnet, a MySQL server in a private subnet, and a small EC2 instance for private subnet HTTPS egress. ECR holds deployment images. Separate S3 buckets hold application objects and backups.

## Configuration and plan

Copy `terraform.tfvars.example` to `terraform.tfvars` and run the following commands from this directory.

```sh
cp terraform.tfvars.example terraform.tfvars
terraform init
terraform fmt -check -recursive
terraform validate
terraform plan -out=aws.tfplan
```

The example pins the AWS region, availability zone and Amazon Linux 2023 AMI. Change the AMI when changing region or deliberately upgrading the base image. The three instance types in the example are x86_64 T3 instances in standard CPU-credit mode. Add `bucket_name_suffix` if the global S3 bucket names are taken. Keep `enable_https_ingress` off until Traefik serves HTTPS.

Use an AWS deployment identity authorized for EC2, VPC, IAM, ECR, S3 and Secrets Manager. In a Learner Lab environment, set `existing_instance_profile_name` to the provided profile and verify the lab's permissions for each service.

Review the plan and estimate before applying. A saved plan is scoped to the configuration and inputs that produced it. Regenerate it after any change or if an earlier plan has gone stale.

## Bootstrap and administration

At boot, the k3s instance installs the pinned k3s version, Docker, AWS CLI, Git and Helm. The MySQL instance mounts its separate encrypted EBS volume and starts the pinned MySQL image via systemd. Populate the `db-root` placeholder with a strong plaintext secret value using Secrets Manager. The systemd service retries while the value is unavailable and passes it to MySQL from a file in `/run`. Terraform carries the secret names only. MySQL client tools are available in the running container using `docker exec -i gym-mysql mysql` or `docker exec -i gym-mysql mysqldump`.

Use `terraform output -json instance_ids` to find an instance for AWS Systems Manager. Use the session to check `cloud-init status --long`, `systemctl status k3s` or `systemctl status gym-mysql` on the respective host. The `application_url` output becomes usable after the Kubernetes deployment. `mysql_private_ip`, `ecr_repository_url`, `s3_buckets` and `secret_names` are inputs to the application and operations stages.

Changing bootstrap user data replaces the affected EC2 instance. The standalone MySQL data disk survives replacement of the DB instance. Back up data off the stack before destroying it. S3 and ECR deletion require empty buckets and an empty registry.

## Network and IaC checks

The public k3s endpoint accepts HTTP through Traefik. Systems Manager provides administrative access. The DB security group accepts port 3306 only from k3s, and the DB has no public address. The NAT instance accepts forwarding traffic only from the private subnet and filters it to TCP 443. The S3 gateway endpoint keeps regional S3 requests off the NAT instance. EC2 metadata requires IMDSv2 with a one-hop limit. The app uses its
own S3-only IAM role through credentials refreshed by the k3s host. See
[the Kubernetes deployment instructions](../k8s/README.md).

Two resource-level Trivy exceptions document deliberate choices. `AWS-0104` applies to HTTPS egress used for AWS API calls, package installation and container pulls. Those destinations use changing IP ranges. The rule is limited to TCP 443, and the private subnet routes this traffic via NAT. `AWS-0132` applies to the buckets using the project's SSE-S3 configuration. Public access is blocked, bucket ownership is enforced and the bucket policy denies plaintext transport.

## MySQL roles and secret delivery

From the repository root, use the AWS CLI profile for the same account as the
Terraform state. Wait for the instances to register with Systems Manager.

```sh
prefix=dv-gaisin-kassym-8605
region=us-east-1
python3 ops/seed_secrets.py "$region" "$prefix"
python3 ops/aws-database.py "$region" "$prefix" database
python3 ops/aws-database.py "$region" "$prefix" sync
python3 ops/aws-database.py "$region" "$prefix" network
```

Initialization loads the 13-character MySQL policy and creates the schema as a
database administrator. Use `DB_AUTO_CREATE_SCHEMA=false` for deployed application
pods because `app_rw` can only read and modify records in `campus.items`. Keep the
default schema initialization in local development. Each deployment should run
`/opt/gym/ops/sync-secrets.sh REGION PREFIX` on the k3s host before updating pods.

For a deployment named in the project namespace, load `DB_PASSWORD` from
`PREFIX-app-secrets`. Run the following command when that deployment is the only
consumer of the `app_rw` credential. Finish one rotation before starting another.

```sh
python3 ops/aws-database.py "$region" "$prefix" rotate DEPLOYMENT
```

The command stages a credential in Secrets Manager, verifies that MySQL accepts
both credentials during the transition, promotes the pending version, syncs the
Kubernetes Secret, and checks both app endpoints after restarting pods. It then
retires the previous MySQL password and checks the app again. If the process
stops after staging and before retirement, rerun the same command to resume.
