# Kubernetes deployment

The AWS deployment uses one k3s node, Traefik, a private MySQL VM and an internal
ClickHouse StatefulSet. ClickHouse uses the node's `local-path` StorageClass.
Its data remains across Pod restarts. Copy data before replacing the node or
deleting the claim.

Use an amd64 application image in the project ECR repository. Tag the image
with its Git commit and use its ECR digest as the deployment input. From a
checkout on the k3s host, run the following as an administrator with the
outputs from the [Terraform stack](../terraform/README.md).

```sh
sudo ./ops/deploy-kubernetes.sh \
  "$region" "$mysql_private_ip" "$storage_bucket" \
  "$ecr_repository_url" "$git_sha" "$ecr_digest" "$app_storage_role_arn"
```

The script synchronizes Secrets Manager values, installs a systemd timer for
ECR pull credentials and temporary S3 credentials, renders the environment
configuration and applies the manifests. Only the S3 IAM role credentials
reach the application volume. Botocore rereads the file through
`credential_process`. The host updates it through a projected Kubernetes Secret
every 20 minutes. The SDK also disables EC2 metadata access explicitly.
The role and host permissions are defined in Terraform for the AWS own-account
track. A lab profile requires permissions for an equivalent storage role.

The HPA targets 60% of requested CPU, with a minimum of two replicas and
a maximum of three. The initial stress run on a 2 GiB node saturated memory
and disk I/O. The reviewed observability setup uses an 8 GiB k3s instance.
Service and Ingress expose the app on the public HTTP address from Terraform.
ClickHouse has no public Ingress. Only the application Pods reach its HTTP port.
Use a query through the application's approved network path or run the
ClickHouse client inside the ClickHouse Pod.

```sh
kubectl -n dv-gaisin-kassym-8605 get deploy,po,svc,ingress,hpa,pvc
kubectl -n dv-gaisin-kassym-8605 top pods
curl --fail "$application_url/readyz"
curl --fail "$application_url/info"
```
