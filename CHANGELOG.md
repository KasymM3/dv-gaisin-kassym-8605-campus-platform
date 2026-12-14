# Changelog

## v0.1.0

- Deploy commit-tagged ECR images to k3s after changes merge to `main`.
- Gate semver deployments on GitHub Environment approval.
- Verify rolling updates and rollback against the live application.
- Keep terminating Pods available briefly while the ingress controller updates its endpoints.
