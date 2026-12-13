# GitHub Actions deployment on AWS

This Terraform configuration targets the existing Gym classes ECR repository and tagged k3s EC2 instance. Apply it with an AWS operator session that can manage IAM and SSM documents. If the account already has the GitHub provider, set `existing_oidc_provider_arn`. Keep the state outside Git and remove this stack before tearing down the main stack.

```bash
terraform -chdir=terraform/cicd init
terraform -chdir=terraform/cicd plan -out=cicd.tfplan
terraform -chdir=terraform/cicd apply cicd.tfplan
terraform -chdir=terraform/cicd output -json github_variables | gh variable set --env-file <(jq -r 'to_entries[] | "\(.key)=\(.value)"')
gh variable set AWS_RELEASE_ROLE --env prod --body "$(terraform -chdir=terraform/cicd output -raw release_role)"
```

Configure the `prod` environment to allow only tags matching `v*` and require approval by the agreed reviewer. Assign the release role variable to that environment after review protection is active. Configure the repository variables before merging the first deployment PR. GitHub uses immutable owner and repository IDs and short-lived OIDC sessions for the protected `main` branch and the `prod` environment. The IAM roles can publish images only to this project's ECR repository and submit only the project's SSM deployment document to the k3s instance. The SSM agent on the host needs support for environment variable interpolation.

Merge to `main` to publish a commit-tagged image and deploy its digest. Push a version tag on a commit in `main` history to start the release workflow. After approval, a semver tag is attached to the same image digest. Use `gh workflow run rollback.yml --ref main` to restore the preceding Kubernetes revision and verify its image and live version. Keep image digests for all revisions that may be rolled back.
