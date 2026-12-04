# Code review and modernization roadmap

Review date: 2026-12-03. Scope: every file on branch `module` at commit `df0cc87`.

## How this was checked

- Read all 26 `.tf` files, the three disabled `.tf_` files, `developer.config.yaml`, the CI workflow and the README.
- Ran `terraform init`, `terraform validate` and `terraform fmt -check` with Terraform 1.13.4.
- Ran a full mocked `terraform test` apply with `mock_provider` for `aws`, `random` and the rest. It needs no AWS credentials. It walks the whole graph and runs the provider's own argument checks. It ran three times: the developer config as shipped, `managed_services: false`, and RDS in place of Aurora.
- Read the downloaded module sources to confirm their defaults: S3 public access block, ECS service security groups, the EFS policy, the SNS policy and EventBridge log delivery.
- Each finding is marked **Verified** (reproduced with a tool) or **Review** (read from the code and AWS's documented behavior, not tested against a live account).

## Executive summary

The project's idea is sound: Magento on ECS/Graviton with managed data services, CloudFront VPC origins, WAF and image resizing. In its current state, though, it **cannot be deployed from a clean checkout**. Even after the deploy blockers are patched, several pieces would deploy but not work together. Examples: Varnish cannot reach the backend, the WAF is never attached, the backend tasks cannot reach RabbitMQ or the internet, and images fail at the CloudFront to Lambda hop. The most serious security problem is the default CloudFront cache behavior. It can serve one customer's dynamic pages to another customer.

| Area | Count | Worst item |
|---|---|---|
| Deploy blockers | 11 | `terraform init` fails on a fresh checkout |
| Runtime breakage | 20 | Varnish cannot resolve `backend` |
| Security | 14 | Cross-user page caching at CloudFront; WAF not attached |
| Maintainability | 10 | 25 of 26 files fail `fmt`; CI always red |

---

## 1. Deploy blockers (apply fails)

| ID | Where | Problem | Status |
|---|---|---|---|
| B1 | `ecs.tf:9`, `ecs.tf:41`, `s3.tf:171` | Three modules have no `version`. Today they resolve to ECS `7.7.0` (needs `aws >= 6.71`) and s3-bucket `5.18.0` (needs `>= 6.44`). `provider.tf:12` pins `aws = 6.16.0`, so `terraform init` fails with *no available releases match the given constraints*. | Verified |
| B2 | `codebuild.tf:99` | `file("${path.module}/buildspec.yml")`, but `buildspec.yml` has never existed in the git history. `validate` fails with *no file exists at "./buildspec.yml"*. | Verified |
| B3 | `locals.tf:16-23` | The `default` workspace crashes with *Invalid index* because `config_files` has no `default` key. `staging` and `production` YAML files are not shipped: `try(file())` returns `""`, then `yamldecode("")` gives `null`, which surfaces as confusing attribute errors. CI validates in `default`, so CI can never pass. | Verified |
| B4 | `s3.tf:68-96` | The media bucket policy uses principal `arn:aws:iam::<acct>:role/*`. Wildcards inside a principal ARN are invalid (*MalformedPolicy*). It also grants `Principal: "*"`, which the module's default public access block rejects (all four flags default to `true`). | Review (module defaults verified) |
| B5 | `lambda.tf:17` | The Lambda container image must already exist in ECR when the function is created. The ECR repository is created in the same apply, so the first apply fails (*Source image ... does not exist*). | Review |
| B6 | `acm.tf:14-15`, no `outputs.tf` | Certificates are created with `validate_certificate = false` and no Route 53 records, and there are no outputs that show the validation CNAMEs. The ALB HTTPS listener and the CloudFront viewer certificate both need an *issued* certificate, so the first apply fails. The README says to approve "by email", but this is DNS validation. | Review |
| B7 | `alb.tf:44-47`, `s3.tf:140-146` | ALB access logs go to a bucket encrypted with `aws:kms`. ALB log delivery supports **SSE-S3 only**, so setting the attribute fails with *Access Denied for bucket*. CloudFront legacy logs also need a customer-managed KMS key policy, not the `aws/s3` key. | Review |
| B8 | `eventbridge.tf:51` | The target ARN is the SSM **document** ARN. To start an Automation from EventBridge, the target must be `arn:aws:ssm:<region>:<acct>:automation-definition/<name>:$DEFAULT`. The EventBridge role also lacks `iam:PassRole` for the document's `assumeRole`. | Review |
| B9 | `elasticache.tf:21-40`, `rabbitmq.tf:43` | With `managed_services: false`, apply fails because the ElastiCache SSM parameters get `null` values. RabbitMQ ignores `rabbitmq.create` and is always created. | Verified |
| B10 | `sns.tf:13-19` | Every subscription uses the map key `"email"`. Two addresses on one topic fail with *Duplicate object key*. | Review |
| B11 | all `.tf` | 25 of 26 files fail `terraform fmt -check`, and the CI fmt step fails. | Verified |

After B1 to B3 are patched (pinning ECS `6.7.0` and the notification module `5.8.1`, adding a stub buildspec and using the `developer` workspace), `terraform validate` passes and the mocked apply passes. B4 to B8 are AWS API-side checks that mocks cannot catch.

---

## 2. Runtime breakage (deploys, does not work)

### Networking between services

- **R1. Varnish cannot reach the backend.** (`ecs.tf:60-71`) The backend registers in Service Connect as `backend`, but Varnish has `service_connect_configuration = null`. Service Connect names resolve only inside tasks that have Service Connect enabled; it creates no DNS records. Fix: enable Service Connect on Varnish in client mode, or use Cloud Map DNS service discovery.
- **R2. Backend tasks have no egress outside the VPC.** (`ecs.tf:171-177`) The tasks use `awsvpc` mode with the module's own security group, and its egress is limited to the VPC CIDR. That blocks payment gateways, shipping and tax APIs, SES SMTP (no order emails), ECS Exec (`ssmmessages`), and S3 through the gateway endpoint (a prefix list, not the VPC CIDR).
- **R3. RabbitMQ (and RDS, when enabled) only admit the EC2 host security group.** (`rabbitmq.tf:100-121`, `rds.tf:84-92`) In `awsvpc` mode, task traffic carries the task security group, not the host's, so connections are dropped. The RabbitMQ security group also opens 5672, 15672, 25672 and 4369, but Amazon MQ RabbitMQ listens on **5671 (AMQPS)** and **443 (console)**.
- **R4. The EFS policy names the wrong role.** (`efs.tf:60-66`) With `iam = "ENABLED"`, ECS mounts with the **task role**, but the policy allows the **task execution role**. The mount is denied. CodeBuild's NFS mount does not use TLS, while the module's default `deny_nonsecure_transport = true` requires it (Review).

### Container configuration

- **R5. The Varnish task references an SSM parameter that does not exist.** (`developer.config.yaml:412-413`) Nothing creates `/<project>/PROJECT`, so the task fails with *ParameterNotFound*.
- **R6. The backend gets only the Aurora secrets, and the list is hard-coded.** (`developer.config.yaml:425-430`) There are no Valkey, RabbitMQ or OpenSearch credentials. The Valkey `auth_token` (`elasticache.tf:58`) is stored nowhere, so Magento cannot authenticate. With `rds.create: true`, the `AURORA_*` parameters do not exist and the task fails.
- **R7. Varnish runs out of memory.** (`ecs.tf:108-122`) `VARNISH_SIZE` equals 100% of the container memory, and a tmpfs of the same size is added on top. Varnish needs headroom; about 75% is the usual guide.
- **R8. The backend has `readonly_root_filesystem = true` and no tmpfs.** PHP-FPM and nginx pid, socket and temp directories need writable paths. (Review: depends on the image.)

### Images path

- **R9. CloudFront to Lambda is rejected.** (`cloudfront.tf:56-69`, `cloudfront.tf:91`) There is no `aws_lambda_permission` for `cloudfront.amazonaws.com` to invoke the function URL. The origin request policy `216adef6…` (AllViewer) forwards the viewer `Host` header, which breaks the OAC-signed request. Use `b689b0a8-53d0-40ab-baf2-68738e2966ac` (AllViewerExceptHostHeader).
- **R10. imgproxy has no `s3:GetObject` on the media bucket.** (`lambda.tf:50-63`) It relied on the public policy from B4.
- **R11. Media in Intelligent-Tiering `ARCHIVE_ACCESS` after 90 days** (`s3.tf:147-154`, `developer.config.yaml:475-476`) must be restored before it can be read. Rarely viewed product images start returning 403 *InvalidObjectState*.
- **R12. The ALB listener rule matches only the apex host.** (`alb.tf:100-102`) `www.` and the other SANs that CloudFront serves get the 418 fixed response.
- **R13. CloudFront uses `viewer_protocol_policy = "https-only"`.** (`cloudfront.tf:93`, `cloudfront.tf:116`) Plain-HTTP visitors get a 403 instead of a redirect.

### Monitoring

- **R14. Alarms are mostly broken.** (`locals.tf:38-44`, `cloudwatch.tf`)
  - `merge()` of maps with shared keys keeps only the last one: 13 defined alarms become 7 (`cluster, connections, cpu, disk, evictions, max_instances, memory`) (Verified). ElastiCache CPU, memory and connections, OpenSearch memory and disk, and ASG disk are lost.
  - `dimensions: ""` produces alarms with no dimension. ElastiCache and OpenSearch publish none, so they sit in `INSUFFICIENT_DATA` forever, and `insufficient_data_actions` sends email.
  - `GroupInServiceInstances >= 2` is always in alarm, because the backend `min_size` is 2.
  - `alb.metrics` are defined but never wired in.
  - Thresholds such as `FreeableMemory < 120480` (about 120 KB) and `FreeStorageSpace < 20480` are meaningless, and Aurora does not publish `FreeStorageSpace`.
  - `disk_used_percent` needs the CloudWatch agent, which is disabled (`ssm_cwa_config.tf_`).

### Fleet and release pipeline

- **R15. Instance refresh never replaces protected instances.** (`asg.tf:26`, `asg.tf:91-98`) ECS managed termination protection marks instances that run tasks as scale-in protected, and the default `scale_in_protected_instances = Ignore` skips them, so new AMIs never roll out. `data.aws_ami.ecs_optimized` with `most_recent` (`data.tf:19-30`) also makes every plan drift when AWS releases a new AMI.
- **R16. Fixed global names collide between environments.**
  - The SSM document name `LatestReleaseDeployment` (`ssm_release.tf:10`) is fixed per account and region.
  - The EventBridge module creates a log delivery source named `default` by default (Verified in module source).
  - A second workspace in the same account fails.
  - The EventBridge dead-letter queue has no SQS queue policy for `events.amazonaws.com`.
- **R17. Two deployment models are half-built.** Code is copied to EFS by CodeBuild, while images are also built for ECR. PHP on NFS is slow. There is no atomic switch, no ECS redeploy after a release and no Varnish or cache flush.
- **R18. Magento has no cron and no queue consumers.** Nothing schedules `bin/magento cron:run` or runs consumers. Indexers, emails, sitemaps and message queues never run.
- **R19. SES is incomplete.** The domain identity is never verified, and there is no DKIM, no MAIL FROM and no SMTP credential output.
- **R20. A single `t4g.nano` NAT instance carries all egress, including ECR image pulls.** (`vpc_network.tf:20-24`, `developer.config.yaml:36-37`) It has a low baseline bandwidth and is a single point of failure. There are no interface endpoints.

---

## 3. Security findings

| ID | Severity | Where | Issue | Fix |
|---|---|---|---|---|
| S1 | **Critical** | `cloudfront.tf:110-119` | The default behavior uses Managed-CachingOptimized (`658327ea…`) for all dynamic Magento pages. The cache key has **no cookies and no query strings**, and its min TTL of 1 s overrides `Cache-Control: no-store/private`. One customer's account, cart or checkout HTML can be served to another for that window. Search, pagination and layered navigation (`?q=`, `?p=`) also collapse into one cached page. | Default behavior: CachingDisabled (`4135ea2d…`) and let Varnish do the full-page cache. Cache only `/static/*` and `/media/*` at the edge. |
| S2 | **Critical** | `waf.tf:8`, `cloudfront.tf` | `aws_wafv2_web_acl` is created but **never attached** (no `web_acl_id`). The rate limits, managed rules and IP sets protect nothing. | Set `web_acl_id = aws_wafv2_web_acl.this.arn`, and add WAF logging. |
| S3 | High | `aurora.tf:32-41`, `rds.tf:19-28`, `rabbitmq.tf:30-39`, `opensearch.tf:42-51` | Database master, RabbitMQ and OpenSearch admin passwords are stored as SSM `String` (plaintext) and in state. The app connects as the DB **master** user. | Secrets Manager (`manage_master_user_password = true`, rotation) or `SecureString` with a customer KMS key. Use a least-privilege app DB user. |
| S4 | High | `developer.config.yaml:559`, `:572`; `lambda.tf` | imgproxy has `IMGPROXY_ALLOW_INSECURE=true` (unsigned URLs), debug headers on and no reserved concurrency. Anyone can request unlimited transforms: a cost and denial-of-service amplifier. | Signed URLs (`IMGPROXY_KEY`/`IMGPROXY_SALT` from Secrets Manager), reserved concurrency, debug headers off. |
| S5 | High | `s3.tf:82-95` | The intended media policy is world `GetObject` **and `ListBucket`**. If it ever applied, anyone could list the whole bucket. | Private bucket read through CloudFront OAC or the imgproxy role only. |
| S6 | High | `ses.tf:9-39` | An IAM user with a long-lived access key (secret in state) and `ses:Send*` on `*`. | Scope it to the identity ARN with a `ses:FromAddress` condition, keep the SMTP credentials in Secrets Manager, rotate them, or use the SES API with the task role. |
| S7 | Medium | `elasticache.tf:63-68`, `opensearch.tf:127-136`, `efs.tf:43-51`, `alb.tf:19-42` | Data stores admit the **entire VPC CIDR**, including the public subnets with the NAT instance. | Security group references from the task security groups only. For the ALB, allow the CloudFront VPC origin security group. |
| S8 | Medium | `codebuild.tf:30-58`, `:77`; `eventbridge.tf:22-31` | CodeBuild has `privileged_mode = true` (not needed), `logs:*` and ENI actions on `*` with no conditions. EventBridge has `ssm:StartAutomationExecution` on `*`. | Least privilege with resource ARNs and the `ec2:Subnet` / `ec2:AuthorizedService` conditions. |
| S9 | Medium | `developer.config.yaml:381-402` | ECR tags are `MUTABLE` and deploys use `:latest`. Scanning is only BASIC, and `force_delete` is on. The lifecycle rule (`tagStatus any`, keep 5) can delete images still in use. | `IMMUTABLE`, git-SHA or digest tags, Inspector enhanced scanning, a lifecycle rule that protects release tags. |
| S10 | Medium | account level | No CloudTrail, GuardDuty, Security Hub, AWS Config, VPC flow logs, WAF logs or IAM Access Analyzer, and ALB/CloudFront logging is broken (B7). This is a gap for PCI DSS v4. | Baseline module (see Phase 1). |
| S11 | Medium | `s3.tf:131`, `efs.tf:38`, `aurora.tf:58`, yaml `deletion_protection` | `force_destroy = true` on **backup** and **releases**, EFS backup off, Aurora `deletion_protection` not wired, backup retention hard-coded to 7 (yaml says 30). One `terraform destroy` erases the data. | AWS Backup plan, deletion protection for production, no `force_destroy` for production. |
| S12 | Low | `cloudfront.tf` | No response headers policy: no HSTS, `X-Content-Type-Options`, `Referrer-Policy` or frame options. | Add a response headers policy. |
| S13 | Low | `.github/workflows/main.yml` | No `permissions:` block (the default token has broad scope), and Trivy findings never fail the job. | `permissions: contents: read`; Trivy `exit-code: 1` for HIGH/CRITICAL. |
| S14 | Low | README, repo root | The README writes `*.plan.out` (which contains secrets) into the repo directory. There is no `.gitignore` and no committed `.terraform.lock.hcl`. Every resource gets a base64-obfuscated tag `Config = "MagenX"` (`locals.tf:33`). | Add `.gitignore` and commit the lock file. Write the tag in plain text or drop it. |

---

## 4. Maintainability

1. There is no input schema: the YAML is `yamldecode`d with no validation. Many YAML keys are silently ignored: `aurora.backup_retention_period`, `deletion_protection`, `storage_type`, `copy_tags_to_snapshot`, `delete_automated_backups`, `db_cluster_parameter_group_family`, `nat_gateway.firewall`, `rabbitmq.create`, `alb.metrics`, `ecs.container.*.instance_type` (overridden by `instance_requirements`).
2. There is no `outputs.tf`: no ACM validation records, CloudFront domain, ALB DNS name or SES DNS records.
3. There is no `required_version`. `use_lockfile` needs Terraform 1.10 or newer.
4. The `.tf_` files are dead code. They reference `local.env.ec2` and `module.s3["system"]`, which do not exist, and describe the old EC2/Debian/CodeDeploy design. The README still documents that design: "4 buckets [system]", CloudWatch agent, CodeDeploy, Graviton3.
5. `data.aws_elb_service_account` is unused. `create_origin_access_identity` creates an OAI that no origin uses.
6. `local.use_us_east_1` means "*not* in us-east-1"; the name inverts the meaning.
7. CI runs only on PRs to `module` that touch `*.tf`, so YAML changes are never validated. There is no tflint, `terraform test`, plan or cost check.
8. Two ECS clusters and two ASGs for two services add AMI, refresh and capacity overhead for little isolation benefit.
9. One root module with about 300 resources and all environments in one state per workspace: a large blast radius and slow plans.
10. README quick start: deploying as root from `/home` in CloudShell (only `$HOME` persists), `2>&1 >` in the wrong order, and claims ("Deploy in a matter of seconds", "zero dependency") that the code does not support.

---

## 5. Roadmap

Each phase ends in a working, tagged release. Phases 0 to 2 restore the design that already exists. Phases 3 and 4 modernize it.

### Phase 0: Make it deploy (about 1 week)

Goal: a clean checkout reaches a successful `apply` in a fresh account, and CI is green.

- [ ] Pin every module version. Raise `hashicorp/aws` to the current 6.x with `~>`. Raise the ECS module to 7.x and adapt to its interface changes. Add `required_version = ">= 1.10"`.
- [ ] Commit `.terraform.lock.hcl`. Add `.gitignore` (`.terraform/`, `*.tfstate*`, `*.plan*`, `state.config`).
- [ ] Ship `buildspec.yml`, or replace the S3 → EventBridge → SSM → CodeBuild chain with an EventBridge → CodeBuild target directly (B2, B8).
- [ ] Guard the workspace: `check` / `precondition` that `terraform.workspace` has a config file, with a clear message. Ship `production.config.yaml.example` and `staging.config.yaml.example` (B3).
- [ ] Split the bootstrap: a `bootstrap/` stack (state bucket, ECR, image seeding) applied first, or a `create` toggle for the Lambda and services until images exist (B5).
- [ ] ACM: optional `route53_zone_id` for automatic validation, otherwise output the validation CNAMEs and document the two-step apply (B6). Add `outputs.tf`.
- [ ] Logs bucket: SSE-S3. Media bucket: a valid private policy (B4, B7).
- [ ] Fix the SNS for-expression keys. Make `create` toggles complete: RabbitMQ, the SSM parameter maps (`if v != null`) (B9, B10).
- [ ] Fix the EventBridge target ARN, `iam:PassRole`, the DLQ policy, unique per-environment names, and `create_log_delivery_source = false` (B8, R16).
- [ ] `terraform fmt -recursive`.
- [ ] CI: `permissions: contents: read`; run on PRs to any branch for `*.tf` **and** `*.yaml`; `terraform init -backend=false`, `validate` in the `developer` workspace, `fmt -check`, tflint (aws ruleset), Trivy or Checkov blocking on HIGH; and **`terraform test` with mock providers** (the harness used for this review works offline).

### Phase 1: Security hardening (1 to 2 weeks)

- [ ] **CloudFront caching (S1):** default behavior CachingDisabled with AllViewer to Varnish. `/static/*` and `/media/*` cached with long TTLs (Magento's versioned static URLs make this safe). A response headers policy with HSTS and the rest. `redirect-to-https`.
- [ ] **WAF (S2):** attach it to CloudFront. Add `KnownBadInputs`, `SQLi`, `AnonymousIpList`, Bot Control (targeted) and an admin-path / login rate limit. Send logs to an `aws-waf-logs-*` destination. Count mode first, then block.
- [ ] **Secrets (S3, S6):** Secrets Manager for the DB (managed master password with rotation), Valkey, RabbitMQ, OpenSearch, imgproxy key/salt and SMTP. ECS `secrets` with Secrets Manager ARNs. A separate least-privilege Magento DB user.
- [ ] **Network (S7):** security group to security group rules only, the ALB restricted to the CloudFront VPC-origin security group, VPC flow logs.
- [ ] **IAM (S8):** least-privilege CodeBuild, EventBridge and SES. Drop `privileged_mode`.
- [ ] **Supply chain (S9):** immutable ECR tags, Inspector enhanced scanning, SHA tags, image signing (optional).
- [ ] **Account baseline (S10):** CloudTrail (org or account), GuardDuty (including ECS runtime monitoring), Security Hub with AWS Foundational and PCI DSS v4.0.1 standards, AWS Config, IAM Access Analyzer.
- [ ] **Data protection (S11):** an AWS Backup plan for Aurora, EFS and S3 (backup and media), with a vault lock for production. Deletion protection and final snapshots for production. No `force_destroy` outside dev.
- [x] ~~**imgproxy (S4):** signed URLs, reserved concurrency, debug headers off, `s3:GetObject` on media only.~~ Dropped: imgproxy is removed (see the migration plan, *Decisions*).

### Phase 2: Make it work end to end (about 2 weeks)

- [ ] **Service wiring (R1):** Service Connect client config on Varnish, or Cloud Map DNS discovery. Add container health checks and ALB health checks through Varnish to `/health_check.php`.
- [ ] **Task egress (R2):** 443 to `0.0.0.0/0` through NAT, the S3 prefix list, and SMTP 587 if SMTP is used.
- [ ] **Security group references (R3):** RDS, RabbitMQ (5671/443), Valkey and OpenSearch admit the backend *task* security group.
- [ ] **EFS (R4):** policy for the task role, access points per path, `transit_encryption` everywhere, elastic throughput, an IA lifecycle.
- [ ] **Generated secrets list (R5, R6):** built from whichever database, cache, queue and search resources were created, so toggles cannot break tasks.
- [ ] **Container sizing (R7, R8):** Varnish malloc at about 75% of memory, tmpfs for `/tmp` and `/run` in the backend, per-container cpu/memory taken from the YAML.
- [ ] **Images path (R11):** media Intelligent-Tiering without the Archive tiers. R9 and R10 are dropped with imgproxy: CloudFront reads the media bucket directly through OAC.
- [ ] **Hosts (R12, R13):** an ALB host rule for every alias, the HTTP to HTTPS redirect at CloudFront.
- [ ] **Observability rewrite (R14):** per-resource alarms with real dimensions, wired ALB/ECS/Valkey/OpenSearch/Aurora alarms, composite alarms, a CloudWatch dashboard, Container Insights (enhanced observability), and a CloudWatch Synthetics canary for home → product → add to cart → checkout.
- [ ] **Fleet updates (R15):** AMI from the SSM parameter `/aws/service/ecs/optimized-ami/amazon-linux-2023/arm64/recommended/image_id`, instance refresh with `scale_in_protected_instances = "Refresh"` and ECS draining, or move to Fargate or ECS Managed Instances (Phase 3).
- [ ] **Magento runtime (R18):** a cron service (one task, or an EventBridge Scheduler → `RunTask` every minute with a lock), a queue-consumer service with autoscaling on queue depth, and deploy hooks (`setup:upgrade --keep-generated`, cache flush, Varnish ban).
- [ ] **Email (R19):** an SES v2 identity with DKIM, a custom MAIL FROM, outputs for the DNS records, and a configuration set with event destinations.

### Phase 3: Modernize the architecture (3 to 6 weeks)

- **Immutable releases (replaces R17).** Build Magento into the backend image in CI: GitHub Actions with OIDC → ECR, `composer install --no-dev`, `setup:di:compile`, `setup:static-content:deploy`. Deploy with ECS **native blue/green** or rolling with the circuit breaker. Remove code-on-EFS and the SSM/CodeBuild release chain.
- **Media on S3, not EFS.** Use Magento's built-in remote storage driver (`--remote-storage-driver=aws-s3`), served through CloudFront OAC. Image resizing stays in Magento, with a module for WebP conversion and compression, instead of imgproxy. EFS then shrinks to `var/` scratch, or goes away.
- **Compute.** Pick one of these three, and remove two-clusters-per-service either way: (a) **Fargate Graviton**, with no ASG, AMI or instance refresh; (b) **ECS Managed Instances**, AWS-managed EC2 with ECS-style placement; (c) one EC2 capacity provider on Graviton4 (`c8g`/`m8g`) with `awsvpcTrunking`.
- **Data tier aligned with the Magento 2.4.8+ support matrix.** Check the 2.4.9 matrix too.
  - Aurora MySQL on Graviton (`db.r8g`/`db.t4g`), or Aurora Serverless v2 with auto-pause for dev and staging, and an RDS Proxy.
  - RDS MySQL 8.0 standard support has ended, so the RDS path should move to 8.4.
  - Amazon MQ RabbitMQ 3.13 → 4.x.
  - OpenSearch 2.19 (or the newest version Magento supports) with multi-AZ standby in production.
  - Valkey 8.x with separate cache and session clusters and the L2 cache plus preload keys.
- **Edge.** CloudFront Functions for URL normalization (strip `utm_*`, `gclid`, `fbclid` before the cache key) and redirects. Evaluate the CloudFront flat-rate plans, which bundle WAF and bot protection, against pay-as-you-go.
- **Networking.** Managed NAT Gateway in production (one per AZ). Keep a NAT instance option for dev. Interface endpoints for ECR (api, dkr), CloudWatch Logs, Secrets Manager, SSM, STS and KMS. Optional dual-stack IPv6.

### Phase 4: Code structure, developer experience and documentation (runs alongside)

- **Module layout.** Refactor the root into internal modules: `network/`, `edge/`, `compute/`, `data/`, `observability/`, `cicd/`, `baseline/`. Split the state per layer (network, data, app) to shrink the blast radius. Consider Terraform Stacks or Terragrunt for multiple environments.
- **Typed configuration.** Keep YAML as the user-facing format, but decode it into typed `variable`s with `validation` blocks, or validate it against a JSON Schema in CI. Fail on unknown keys.
- **Tests.** `terraform test` suites with mock providers for each toggle combination (aurora/rds, managed services off, multi-AZ on), plus `check` blocks for invariants: the WAF is attached, no public buckets, alarms have dimensions.
- **Tooling.** Renovate for module and provider bumps. pre-commit with `terraform fmt`, tflint, terraform-docs and Checkov. An Infracost diff comment on PRs.
- **Documentation.** Rewrite the README:
  - an accurate architecture diagram (ECS, not EC2);
  - prerequisites and the two-step bootstrap;
  - a configuration reference generated from the schema;
  - a cost table per environment size and upgrade notes;
  - a security model and shared-responsibility notes;
  - a PCI scope statement.
  Drop or substantiate the marketing claims. Delete the `.tf_` files, or move them to `legacy/` with a note.

---

## 6. Suggested order for the first pull requests

1. `chore: pin modules, bump provider, fmt, lock file, gitignore` (B1, B11, S14)
2. `fix: workspace guard, example configs, outputs` (B3, B6)
3. `fix(ci): validate in developer workspace, mock terraform test, blocking scans` (S13)
4. `fix(security): attach WAF, fix CloudFront cache behaviors` (S1, S2, R13)
5. `fix(storage): bucket policies, log bucket SSE-S3, media tiering` (B4, B7, R11, S5)
6. `fix(ecs): service connect, task SG egress/ingress, EFS task role, secrets list` (R1 to R6)
7. ~~`fix(images): lambda permission, origin request policy, S3 read, signed URLs` (R9, R10, S4)~~ Dropped with imgproxy.
8. `feat(secrets): move credentials to Secrets Manager` (S3, S6)
9. `fix(monitoring): rewrite alarms` (R14)
10. `feat(magento): cron and consumer services` (R18)

PRs 1 to 3 restore a working CI baseline. PRs 4 and 5 close the two critical security issues. Every later PR is then checked by the mocked `terraform test`.
