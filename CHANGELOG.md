# Changelog

## [1.0.0] - 2026-12-14

- Scan the application image layers and metadata for secrets in CI.
- Verify the public rolling update under a two-minute request stream.
- Document the resized node, AWS backup restore, operational dashboard and demo.

## [0.2.0] - 2026-12-14

- Version the AWS foundation and k3s platform configuration.
- Add least-privilege MySQL initialization, daily S3 backups, an isolated restore drill and observability.

## v0.1.0

- Deploy commit-tagged ECR images to k3s after changes merge to `main`.
- Gate semver deployments on GitHub Environment approval.
- Verify rolling updates and rollback against the live application.
- Keep terminating Pods available briefly while the ingress controller updates its endpoints.
