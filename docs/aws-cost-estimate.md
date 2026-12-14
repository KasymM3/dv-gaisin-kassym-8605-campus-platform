# AWS cost estimate

[Open the saved AWS Pricing Calculator estimate](https://calculator.aws/#/estimate?id=44518caf01d542b32a80435a91d4669c9f35d634)

The calculator reports **USD 54.72 per month** with **USD 0.00 upfront**. The baseline uses 730 hours of continuous Linux On-Demand operation in US East (N. Virginia). The EC2, EBS, public IPv4, S3 bucket, ECR repository and Secrets Manager inventory was checked in AWS on 14 December 2026 (UTC+5).

| Calculator line | Inputs | USD/month |
|---|---|---:|
| k3s EC2 | One `t3.small`, 40 GiB gp3 | 18.38 |
| MySQL EC2 | One `t3.small`, 12 GiB gp3 root and 20 GiB gp3 data | 17.74 |
| NAT EC2 | One `t3.micro`, 8 GiB gp3 | 8.23 |
| Public IPv4 | Two continuously in-use addresses | 7.30 |
| Secrets Manager | Seven secrets and 10,000 API calls/month | 2.85 |
| ECR | One private repository, 1 GB/month | 0.10 |
| S3 Standard | Two buckets, 5 GB total, 1,000 PUT/COPY/POST/LIST and 10,000 GET/other requests/month | 0.12 |
| **Calculator total** | | **54.72** |

Storage for ECR and S3 and request counts are modelling assumptions. The calculator uses zero billable data transfer in this baseline. Credits, taxes, chargeable transfer and snapshots are outside the estimate. The four gp3 volumes total 80 GiB with baseline IOPS and throughput. The architecture has no managed NAT Gateway.

The AWS stack was still provisioned at the time of this estimate. Archive required evidence and data outside the stack before teardown. The AWS Calculator export is included with the report deliverables.

## Updated AWS configuration after the in-place resize

The saved AWS Pricing Calculator baseline above used `t3.small` for k3s. The existing k3s instance was updated to `m7i-flex.large` in the same availability zone. The AWS Price List API reports $0.09576/hour for Linux On-Demand in us-east-1. The original k3s rate was $0.0208/hour. With the same 730-hour utilization and unchanged storage and networking assumptions, the increase is **$54.72/month**, for an updated **$109.44/month** estimate before credits and taxes.

The account-wide AWS Budget alerts on actual spend above 80% and 100% of the $120 monthly threshold. This is an alerting threshold for account charges rather than a charge cap.
