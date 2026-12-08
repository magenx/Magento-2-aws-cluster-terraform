# Plan: Terragrunt + OpenTofu

Rebuilds the single root module (about 300 resources, one state per
workspace) as OpenTofu modules that Terragrunt runs as units, with one state
per unit. GitHub Actions plans and applies everything.

## Starting point

- **No environment is running.** There is no state to migrate. The code can
  be restructured freely, and the review findings can be fixed while each
  part is moved.
- **Accounts:**
  - `production` runs in its own AWS account.
  - `staging` runs in its own AWS account.
  - `developer` shares the staging account.
  - Both accounts use the same region, set once in `root.hcl`.
  - A new account later means a new account directory, with nothing else
    changed.
- **CI runs every plan and apply.** People apply by hand only once per
  account, for the bootstrap.

## Layout

```text
modules/                        OpenTofu modules, one per unit
  account/ foundation/ network/ registry/ storage/ data/ edge/ compute/ release/
  _shared/                      providers, common variables and locals, copied into every unit
units/                          Terragrunt unit definitions: source module, dependencies, inputs
live/
  root.hcl                      backend, providers, state encryption, common inputs
  staging-account/
    account.hcl                 account ID and account-wide settings
    account/terragrunt.hcl      per-account unit (bootstrap)
    developer/  config.yaml  terragrunt.stack.hcl
    staging/    config.yaml  terragrunt.stack.hcl
  production-account/
    account.hcl
    account/terragrunt.hcl
    production/ config.yaml  terragrunt.stack.hcl
.tool-versions                  pins opentofu and terragrunt (CI and local)
```

- `config.yaml` stays the user-facing configuration, one file per
  environment. Add input validation to it (review section 4.1) while the
  modules are rewritten.
- The environment and the account come from the path. There are no
  workspaces.
- The generated AWS provider sets `allowed_account_ids` from `account.hcl`.
  A staging plan that runs with production credentials then fails before it
  touches anything.

## Units

### Per account: `account`

Resources that exist once per AWS account. Today they are per workspace, so
two environments in one account would collide on them.

- **State:** the S3 state bucket and the KMS key that encrypts the state.
  - Bucket: versioning on, public access blocked, TLS-only policy.
  - Key: rotation on, 30-day deletion window. The key policy denies
    disabling or deleting it to everyone except the break-glass admin.
- **GitHub OIDC provider**, moved from `github_oidc.tf`. An account holds only
  one.
- **CI roles:** `plan` and `apply` (see *CI*).
- **ECR registry scanning configuration** (`module.ecr_registry_config`): one
  per account and region.
- **Cost:** the Cost Explorer anomaly monitor and subscription (one service
  monitor per account), and the account budget.
- **Audit (S10, lean):** a multi-region CloudTrail trail of management
  events (the free first copy) with log file validation, to a versioned
  bucket `<name>-audit-<account id>` encrypted with its own key and expired
  after `audit.log_retention_days` (365); and an account IAM Access Analyzer
  whose active findings an EventBridge rule sends to the
  `<name>-security-alerts` topic (the `alert_emails`).
  Left out for cost: AWS Config, Security Hub, GuardDuty, CloudTrail data
  events, Insights and CloudWatch Logs delivery. Add them if the store comes
  into fuller PCI DSS scope (card data entered on its own pages).

### Per environment

| Unit | Contents (today's files) | Depends on |
| --- | --- | --- |
| `foundation` | SNS topics (`sns.tf`), ACM certificates (`acm.tf`), WAF (`waf.tf`), SES (`ses.tf`), and the IAM roles other units use: CodeBuild, ECS task and task execution roles | none |
| `network` | VPC (`vpc_network.tf`), VPC flow logs, and **all security groups** with their rules: ALB, backend, Varnish, data stores, EFS, CodeBuild | foundation (KMS key of the flow logs) |
| `registry` | ECR repositories (`ecr.tf`, without imgproxy) and the image push role (`github_oidc.tf`, already written) | none |
| `storage` | S3 buckets (`s3.tf`) and EFS (`efs.tf`) | foundation, network |
| `data` | Aurora or RDS, ElastiCache, OpenSearch, RabbitMQ | foundation, network |
| `edge` | ALB, CloudFront (`/media/*` from the private media bucket through OAC), WAF association | foundation, network, storage |
| `compute` | ECS clusters and services, ASGs, CloudWatch alarms | foundation, network, storage, registry, edge, data |
| `release` | CodeBuild, EventBridge, SQS | foundation, network, storage, compute |

```mermaid
graph LR
  account -.-> foundation
  account -.-> registry
  foundation --> network
  foundation --> storage
  network --> storage
  foundation --> data
  network --> data
  foundation --> edge
  network --> edge
  storage --> edge
  registry --> compute
  edge --> compute
  data --> compute
  storage --> compute
  compute --> release
  storage --> release
```

### Why these boundaries

Today the files form one dependency cycle: `alb → s3 → codebuild → efs → ecs
→ alb`, plus `alb ↔ cloudfront`, `ecr ↔ lambda`, and the data stores'
security group rules pointing at the backend group. Each unit needs a clear
place in a one-way order, so the cycle is removed at its source:

- **The IAM roles move to `foundation`.** Bucket policies, the EFS policy and
  the ECS services all point at roles that no longer depend on them.
- **ECS uses roles from `foundation`**, not roles the ECS module creates
  itself. This fixes a review finding: the EFS policy names the task
  *execution* role, but ECS mounts EFS with the *task* role.
- **All security groups move to `network`.** Rules that reference other
  groups stay inside one unit, so `data` no longer depends on `compute` or
  `edge`.
- **ALB and CloudFront share `edge`,** so the origin secret
  (`random_uuid.secret_header`) stays in one unit.
- **imgproxy and its Lambda function go away** (see *Decisions*), and with
  them the `ecr ↔ lambda` cycle.
- **`compute` depends on `data` for order only.** ECS reads the endpoints
  from SSM parameters at runtime, and they must exist before the first task
  starts.

Each unit outputs only the values other units use: IDs, ARNs, names. It does
not output whole module objects. No secret crosses units as an output. The
data stores keep their credentials in Secrets Manager (S3), and `compute`
gets only the secret ARNs.

## Phases

Each phase is one or more pull requests. CI must be green before the next one.

### Phase 0: Tooling (1 PR) — done

- `.tool-versions` pins OpenTofu 1.13.11, Terragrunt 1.2.4, Trivy 0.76.2 and
  pre-commit 4.7.0, the same versions locally and in CI.
- `.gitignore`: state, plan files, `.terraform/`, `.terragrunt-cache/`,
  `.terragrunt-stack/`.
- `.pre-commit-config.yaml`:
  - hooks: `tofu fmt`, `terragrunt hcl fmt`, Trivy config scan (HIGH and
    CRITICAL fail);
  - the hooks call the pinned tools directly, so no hook code is
    downloaded;
  - Trivy cannot evaluate today's root: the configuration comes from the
    YAML file and the workspace. It starts finding issues once the units
    read `var.config_file` (phase 2).
- `scripts/lock-providers.sh` writes the lock files for `linux_amd64`,
  `linux_arm64` and `darwin_arm64`. Each module gets its lock file in
  phase 2, from `tofu`.
- Dependabot: registry modules, providers and GitHub Actions. It does not
  read `.tool-versions`.
- All `.tf` files formatted, whitespace only (B11).
- The three unpinned modules are pinned: ECS 6.7.0 and S3 notification
  5.8.1 (B1). `required_version = ">= 1.11.0"`. Init, validate and the
  mocked test pass.
- Not done:
  - tflint: Homebrew dropped it after its license change, and its version
    could not be checked from here;
  - the AWS provider bump: it comes per module in phase 2, where each module
    is rewritten anyway.

### Phase 1: Shared code and account bootstrap (2 PRs) — done

1. `live/common.hcl`, `live/root.hcl` and `modules/_shared`:
   - `common.hcl`: the region, the resource prefix (`name`) and the GitHub
     repository, set once (later replaced by environment variables, so the
     repository works as a template: see below);
   - backend: S3 in the unit's account, `use_lockfile`, SSE-KMS with the
     state key; a local file while an account is bootstrapped;
   - state and plan encryption (`aws_kms` key provider, `aes_gcm`,
     `enforced`) for the environment units;
   - AWS providers with `allowed_account_ids` and `default_tags`, plus the
     `us-east-1` alias for the environment units;
   - the `project` and `environment` inputs for the environment units, and
     the decoded `config.yaml` for the unit files;
   - `modules/_shared/common.tf`: those two variables, `name_prefix` and the
     account, partition and region. Each environment module links to it, so
     `tofu test` runs on the module alone.
2. `modules/account` with its unit for both accounts:
   - state bucket and key, GitHub OIDC provider, CI roles, ECR registry
     scanning, budget and cost anomaly alerts;
   - every name is fixed by `name` and the account ID (`<name>-tfstate-<id>`,
     `alias/<name>-tfstate`, `<name>-ci-plan`, `<name>-ci-apply`), so
     `root.hcl` and CI build them instead of copying outputs;
   - `tofu test` with a mocked provider: the staging and production settings,
     and rejected input.

The installation's identity is not in the files: `root.hcl` reads
`AWS_REGION`, `PROJECT_NAME`, `GITHUB_REPOSITORY` and, per
`live/<prefix>-account`, `<PREFIX>_ACCOUNT_ID` and `<PREFIX>_ALERT_EMAILS`
from the environment (GitHub repository variables in CI, `.env` locally), and
stops with a message naming any that is missing. The provider refuses every
account but that one. The repository works as a template: set the variables,
bootstrap the accounts, merge.

Bootstrap each account once. An administrator runs it from a workstation,
because the CI roles do not exist yet. The steps are in
[`live/README.md`](../live/README.md):

1. `ACCOUNT_BOOTSTRAP=true terragrunt run -- apply` in
   `live/<account>/account`, with the state in a local file.
2. `terragrunt run -- init -migrate-state` moves it into the new bucket.
3. A plan with no changes, then the local file is deleted.

From then on CI manages this unit too. Its state is encrypted at rest
(SSE-KMS) but not with OpenTofu state encryption, because the unit manages
the key. It holds no secrets.

Checked here with Terraform 1.13 standing in for OpenTofu: the module tests,
`fmt`, `validate` of the module with the generated backend and provider, the
S3 backend settings, and the HCL syntax of the Terragrunt files. Not run
here: Terragrunt itself, the `encryption` block (OpenTofu only), and the
provider lock files. Run `terragrunt run -- plan` and
`scripts/lock-providers.sh` with the pinned tools before the first
bootstrap.

### Phase 2: Environment units (one PR per unit, in dependency order) — done

`foundation` → `network` → `registry` → `storage` → `data` → `edge` →
`compute` → `release`.

Each PR includes:

- **The module**, moved from today's files. The review findings in that area
  are fixed in the same PR:
  - `foundation`: B6, B10, S6;
  - `network`: S7;
  - `registry`: S9; the image push role looks up the OIDC provider from the
    `account` unit and no longer creates one;
  - `storage`: B4, B7, R11, S5, S11;
  - `data`: B9, S3, S11;
  - `edge`: S1, S2, S12, R13; CloudFront serves `/media/*` from the media
    bucket through OAC, with a long-TTL cache policy;
  - `compute`: R1 to R6, R14, R18;
  - `release`: B2, B8, S8.

  B3 (workspaces) goes away with the workspaces, and B5, S4, R9 and R10
  with imgproxy. B11 and S14 are fixed in phase 0, S13 in phase 3.
- **The unit file** with `mock_outputs` for its dependencies, so
  `validate` and `plan` run before anything exists.
- **`tofu test`** with mock providers in the module, covering:
  - the main configuration switches (Aurora or RDS, managed services off,
    multi-AZ);
  - the invariants the review asked for (WAF attached, no public buckets,
    alarms with dimensions).
- **The unit added** to `live/staging-account/developer/terragrunt.stack.hcl`.

The root `*.tf` files are deleted in the last PR of this phase, together
with workspaces and `developer.config.yaml` at the root. Done: the disabled
`ssm_*.tf_` drafts went with them. Until phase 3 replaces it,
`.github/workflows/main.yml` still validates the removed root module.

Conventions, set by the first unit:

- **Typed inputs.** Each unit file maps its sections of `config.yaml` to the
  module's variables. The variables carry types, defaults and validation, so
  a typo or a wrong value fails the plan with a clear message (review 4.1).
  Tests set the variables directly.
- **Names** start with `<project>-<environment>` (`name_prefix`), at most 24
  characters, because developer and staging share an account.
- **Roles before resources.** `foundation` creates the roles that resource
  policies in later units name (EFS, S3). The unit that owns a resource
  attaches the permissions for it to the role.
- **One KMS key per environment** (`foundation`) for topics, secrets, log
  groups and queues.

Progress:

- [x] `foundation`: KMS key; SNS topics with one subscription per address
  (B10); ALB and CloudFront certificates with validation records as outputs,
  or created and awaited with `route53_zone_id` (B6); CloudFront web ACL with
  the known-bad-inputs rule group added; SES v2 identity with DKIM and a
  configuration set; the SMTP user limited to the domain, its credentials in
  Secrets Manager (S6); ECS task and execution roles and the CodeBuild
  role (the SSM automation role was removed: nothing used it). The budget topic moved to the `account` unit. The web
  ACL also runs the SQL injection rule group and logs to
  `aws-waf-logs-<name_prefix>` in us-east-1, with the authorization and
  cookie headers redacted (S2).
- [x] `network`: the `magenx/vpc` module, and all ten security groups with
  their rules in one place. The ALB admits only the CloudFront origin-facing
  prefix list; the data stores admit only the backend tasks (S7); RabbitMQ
  on 5671 (R3); the backend reaches the internet on 443 and 587 only (R2).
  VPC flow logs (REJECT by default, `flow_logs` in `config.yaml`) go to the
  log group `/aws/vpc/<name_prefix>/flow-logs`, encrypted with the
  environment key, through a delivery role scoped to the account's flow logs
  (S10). `magenx/vpc` 1.2.1 scopes the NAT setup document per project (so
  `staging` can join `developer` in the staging account), admits only the
  VPC CIDR to the NAT instances, has no unused endpoint security group and
  assigns no public IPs on launch.
- [x] `registry`: repositories named `<name_prefix>/<image>`, IMMUTABLE tags
  and no `force_delete` unless `config.yaml` says otherwise, a lifecycle
  policy that expires untagged images first and keeps the newest tagged ones
  (S9). The image push role uses the account's OIDC provider and trusts the
  `<environment>-images` GitHub environment, apart from the CI apply jobs.
  Registry scanning is set per account (`account` unit).
- [x] `storage`: buckets named `<name_prefix>-<role>-<account id>`, all
  private and TLS-only (S5); no `force_destroy` unless `config.yaml` sets it
  (S11); logs on SSE-S3 for ALB log delivery (B7); releases and backups on
  the environment key; media in Intelligent-Tiering without archive tiers
  (R11). The edge unit owns the media bucket policy, because only it knows
  the distribution ARN. EFS encrypted, elastic throughput, IA lifecycle,
  AWS Backup on, a policy for the backend *task* role and CodeBuild over TLS
  (R4, S11). The bucket grants for the foundation roles are attached here.
- [x] `data`: Aurora MySQL or RDS MySQL from one `database` section, with a
  major `engine_version` resolved to its default minor and no automatic
  minor upgrades; deletion protection and a final snapshot by default (S11);
  reader autoscaling for Aurora. Valkey replication groups encrypted in
  transit and at rest with an auth token (S3); OpenSearch with fine-grained
  access control, HTTPS only and encrypted logs; RabbitMQ on the environment
  key. Each service is built only when its `create` is true (B9). Passwords
  live in Secrets Manager under `<name_prefix>/`, not in plain SSM
  parameters. Alarms carry the dimensions their metrics publish: instance
  identifiers, cache node ids, domain name with account id (R14). The unit
  outputs `container_environment` and `container_secrets` for the created
  services only (R6), with the names the container images read (see
  *Container images and media in S3*): `MARIADB_HOST`,
  `MARIADB_READER_HOST`, `MARIADB_PORT`, `MARIADB_DATABASE`,
  `MARIADB_USER`, `MARIADB_PASSWORD`, `VALKEY_<GROUP>_HOST` per Valkey
  group (`VALKEY_SESSION_HOST`, `VALKEY_CACHE_HOST`), `VALKEY_PORT`,
  `VALKEY_TLS`, `VALKEY_PASSWORD`, `OPENSEARCH_HOST`, `OPENSEARCH_PORT`,
  `OPENSEARCH_TLS`, `OPENSEARCH_USER`, `OPENSEARCH_PASSWORD`,
  `RABBITMQ_HOST`, `RABBITMQ_PORT`, `RABBITMQ_VHOST`, `RABBITMQ_SSL`,
  `RABBITMQ_USER`, `RABBITMQ_PASSWORD`. A `<name_prefix>/magento` secret
  holds the Magento encryption key and GraphQL ID salt (`CRYPT_KEY`,
  `GRAPHQL_ID_SALT`), generated once.
- [x] `edge`: internal ALB as a CloudFront VPC origin, reachable only
  from the CloudFront origin-facing prefix list on 443, so the plain HTTP
  listener and the shared secret header are gone. Invalid headers dropped,
  access logs under `alb/` (B7), a host rule for every alias (R12), the
  fixed response for anything else. CloudFront has the web ACL attached
  (S2); the default behavior is not cached and passes every viewer header,
  cookie and query string to Varnish (S1); `static_paths` are cached from
  the ALB with only the Host header forwarded; `media_paths` are read from
  the media bucket through origin access control, and this unit owns that
  bucket policy (B4). HTTP viewers are redirected (R13) and responses carry
  HSTS and the other security headers (S12). Country blocking stays in the
  web ACL only. Alias records in Route 53 with `route53_zone_id`, or the
  `dns_records` output to add by hand. The foundation certificates must be
  issued before this unit is applied.
- [x] `compute`: one ECS cluster per environment and one EC2 fleet (Auto
  Scaling group and capacity provider) per service kind, `varnish` and
  `backend`. The ECS-optimized AMI resolves from its SSM parameter at
  launch, so plans do not drift, and instance refresh replaces the
  scale-in protected instances (R15). Instances use IMDSv2, and tasks
  cannot reach the instance credentials; Spot capacity above an on-demand
  base when `asg.spot` is set. A service runs one or more containers in
  one task (the backend is nginx and php-fpm); Varnish sits behind the ALB
  and reaches nginx as `nginx` through Service Connect (R1), and Magento
  purges Varnish as `varnish`. Every container gets `PROJECT`,
  `ENVIRONMENT`, `BRAND` and `DOMAIN` (R5); app containers get the data
  hosts and secrets and the SMTP credentials (R6); `mount_efs` containers
  mount the EFS access points over TLS with the task role (R4). A `cron`
  service on the backend fleet runs Magento cron, which also starts the
  queue consumers (R18). Tasks without a service (`ecs.task`) are run on
  demand, such as the Magento CLI. Limits are set on the task only,
  so the Service Connect proxy fits. Task count follows CPU; alarms carry
  ClusterName and ServiceName (R14). The foundation roles are now keyed by
  fleet (`ecs.fleet`), and `cron` uses the backend roles.
- [x] `release`: an upload of `<key_prefix><name>.tar.gz` to the releases
  bucket starts the CodeBuild project through EventBridge; the SSM
  Automation document in between is gone, with its wrong target ARN (B8)
  and its fixed name (R16). The buildspec ships with the module (B2): it
  mounts the `public` and `releases` access points over TLS with IAM,
  unpacks the archive to `releases/<name>`, renames a new `current` symlink
  over the old one and redeploys the backend services, then keeps the
  newest `keep_releases` (R17). Keys outside the prefix or with unsafe
  characters are refused. Privileged mode stays, because the TLS and IAM
  mount needs it; the events role may start this project only, and the
  CodeBuild role may redeploy only the backend services (S8). Undeliverable
  events go to an encrypted dead-letter queue with a policy for this rule
  and an alarm (R16). With `release.setup` the build runs `setup:upgrade
  --keep-generated` in the `magento` task after the switch and before the
  redeploy; if it fails, `current` points back at the previous release and
  nothing is redeployed.

### Container images and media in S3 (Terraform side) — done

The services run the images of `magenx/Magento-2-docker-configuration`,
pushed to this environment's ECR repositories (`php`, `nginx`, `varnish`,
`cron`, `magento`) by that repository's workflows (`image_push`).

- Media is Magento remote storage on the media bucket: the app containers
  get `REMOTE_STORAGE_DRIVER=aws-s3`, `REMOTE_STORAGE_BUCKET` and
  `REMOTE_STORAGE_REGION`, and the backend task role reads and writes the
  bucket, object ACLs included. CloudFront serves `/media/*` from the
  bucket, so no container shares a media volume.
- `magento.root_path` is `MAGENTO_ROOT_PATH` of the images
  (`/opt/<brand>/magento`); the EFS access points mount under it with the
  user of the hardened images (65532), and the release build mounts them at
  the same paths, so `public/current` resolves in both.
- Varnish is one task: Service Connect sends a purge to one Varnish task.
  More Varnish tasks need a purge fan-out first.

Still to change in the docker configuration repository:

- `env.php` reads the hosts, ports and TLS settings from the environment
  above instead of the compose host names, and `VALKEY_PASSWORD` instead
  of `REDIS_PASSWORD`; it configures remote storage from
  `REMOTE_STORAGE_*`.
- nginx listens on port 80 on all addresses and passes PHP to
  `127.0.0.1:9000`, uses the VPC resolver (`169.254.169.253`), logs to
  stdout and stderr, and drops the imgproxy `/media/` rule.
- The Varnish purge ACL admits `127.0.0.1` (the Service Connect proxy),
  which it does today.
- Images are built for ARM64 (`ecs.cpu_architecture`) and pushed to ECR.
- Versions match the AWS services: OpenSearch 3.x in the images against
  `search.engine_version`, RabbitMQ 4.x against `mq.engine_version`.
- Resized catalog images are written to S3 by Magento; run
  `catalog:images:resize` in the `magento` task after the first import.

### Phase 3: CI pipeline (1 to 2 PRs) — done

The workflows of *CI*, with the work in scripts that run the same way on a
workstation:

- `.github/actions/setup-tools` installs the versions of `.tool-versions`:
  OpenTofu with the official `opentofu/setup-opentofu` action (wrapper off,
  so Terragrunt reads tofu's own output), and Terragrunt, Trivy and TFLint
  0.66.0 (added now) with `scripts/ci/install-tools.sh`, from their GitHub
  releases, each checked against its release checksum file.
- `.github/actions/aws-credentials` signs the job in with the official
  `aws-actions/configure-aws-credentials` action and the job's OIDC token,
  as the account's `<PROJECT_NAME>-ci-plan` or `<PROJECT_NAME>-ci-apply`
  role, from the GitHub variables `<PREFIX>_ACCOUNT_ID`, `PROJECT_NAME` and
  `AWS_REGION`, which every workflow puts in the job environment.
- Third-party code in the workflows: `actions/checkout`,
  `opentofu/setup-opentofu` and `aws-actions/configure-aws-credentials`,
  each pinned to a commit SHA and updated by Dependabot (`.github/actions/*`
  included).
- `scripts/ci/check.sh` runs the checks that need no credentials: `tofu fmt`,
  `terragrunt hcl fmt`, TFLint with the AWS ruleset (`.tflint.hcl`), `tofu
  validate` and `tofu test` per module, Trivy (HIGH and CRITICAL fail),
  ShellCheck. pre-commit gains the TFLint hook.
- `scripts/ci/run.sh` plans, applies or checks drift of one environment
  (`terragrunt run --all`), optionally with its account unit first, and
  writes one result line per unit to the job summary.
- `scripts/ci/account-configured.sh` lets the workflows skip, with a
  warning, an account whose GitHub variables are not set yet, as they skip
  an environment without a directory.
- `scripts/ci/smoke-test.sh` waits for the ECS services to be stable (the
  gate) and requests the domain through CloudFront (a warning only before
  the first release).
- The plan role may now read secret values through Secrets Manager: a plan
  refreshes the secret versions of `data` and `foundation`, which
  `ReadOnlyAccess` cannot read.
- The old `main.yml`, which validated the deleted root, is gone.

Not checked from here: the workflows ran through actionlint and the scripts
through ShellCheck, with a stand-in for Terragrunt, but no workflow has run
on GitHub yet. Before the first run:

- create the GitHub environments of `live/README.md`;
- make `module` the default branch, or allow the default branch in the
  `-plan` environments, because scheduled drift checks run on it.

### Phase 4: First deployment — not started

Waits for the region and account IDs in `live/`, the account bootstraps,
GitHub access for CI, and images in ECR (docker configuration repository).

Per environment: `developer`, then `staging`, then `production`.

1. Merge, so CI applies `account`, `foundation` and `registry`.
2. Add the DNS records for the ACM certificates, and wait until they are
   issued (B6). The `foundation` outputs list the records.
3. Run the image workflow so the ECR repositories have images. The ECS
   services start their tasks once the images exist.
4. Re-run the apply job. Terragrunt applies the remaining units in
   dependency order.
5. Smoke test: CloudFront domain, ALB health, ECS services stable, Varnish
   hit ratio, a product image from `/media/` through CloudFront.

`production` gets the same steps, with a reviewer approving each apply.

### Phase 5: Documentation — done

- The README describes the new setup: architecture (with a diagram),
  repository layout and units, prerequisites, first deployment, releases,
  the CI flow, adding an environment or an account, sizing and cost, and
  security. The project introduction, contact and support sections stay.
- Claims that no longer hold are gone: SSM documents, Parameter Store,
  the CloudWatch agent, the imgproxy Lambda function, the PHP socket and
  the old Infracost total.
- Cost: the README lists the cost drivers per setting and the developer
  values, and points to Infracost and the account budget. It states no
  total, because none could be computed from here.
- The `.tf_` drafts were deleted with the root configuration in phase 2.

## CI

GitHub Actions, with no stored AWS keys.

### Roles per account

Created by the `account` unit, assumed with GitHub OIDC.

| Role | Trusted subject | Permissions |
| --- | --- | --- |
| `plan` | `repo:<org>/<repo>:pull_request` (staging account only) and `repo:<org>/<repo>:environment:<env>-plan` | `ReadOnlyAccess`; read and write on the state bucket's `*.tflock` objects; decrypt with the state key |
| `apply` | `repo:<org>/<repo>:environment:<env>` for the environments in that account | permissions the units need (start from `AdministratorAccess`, narrow once stable); state bucket and key |

The production account trusts no `pull_request` token. A plan can read
everything in the state, so a pull request could print production secrets.
Production plans run only in the `production-plan` environment, on the
default branch.

### Workflows

| Trigger | Jobs |
| --- | --- |
| Pull request (`pull-request.yml`) | `tofu fmt -check`, `terragrunt hcl fmt --check`, TFLint, `tofu validate` and `tofu test` per module, Trivy config scan, ShellCheck; then `terragrunt run --all -- plan` for `developer` (with the staging account unit) and `staging`. One comment per environment holds the result line of each unit; the full plan stays in the job log. Forks and Dependabot get no OIDC token: checks only |
| Merge to `module` (`deploy.yml`) | apply the staging account and `developer`, smoke test; then apply `staging`, smoke test; then plan the production account and `production`, and apply them after a required reviewer approves, only when the plan has changes |
| Weekly schedule (`drift.yml`) | `plan -detailed-exitcode` in every environment and account unit; a job with drift fails, so GitHub notifies |

- One concurrency group for the deploy workflow, so two applies never
  overlap and a newer merge waits instead of cancelling an apply. The S3
  lock file guards the same thing at state level; plans wait up to 10
  minutes for it.
- Applies run `terragrunt run --all --non-interactive -- apply`. The
  production reviewer approves the plan of the job before; the apply job
  plans again rather than applying saved plans, because a unit whose
  dependencies are not applied yet is planned with mock outputs. A change
  between the two shows in the apply log.
- Actions are pinned by commit SHA. Dependabot updates the actions, the
  module pins and the providers; `.tool-versions` and the TFLint ruleset in
  `.tflint.hcl` are updated by hand.

## Terragrunt configuration

`live/root.hcl` (written in phase 1) is included by every unit. It finds the
account from the nearest `account.hcl` and, for environment units, the
environment from the nearest `config.yaml`. The state key is
`<environment>/<unit>/tofu.tfstate`, or `account/tofu.tfstate` for the
account unit.

`live/staging-account/developer/terragrunt.stack.hcl`:

```hcl
unit "foundation" {
  source = "../../../units/foundation"
  path   = "foundation"
}

unit "network" {
  source = "../../../units/network"
  path   = "network"
}

# ...registry, storage, data, edge, compute, release
```

## Risks

| Risk | Guard |
| --- | --- |
| An apply hits the wrong account | `allowed_account_ids` in the provider; one role per account, trusted only for that account's environments |
| State secrets leak | Encrypted state; no `pull_request` trust in production; secrets in Secrets Manager rather than in outputs |
| The KMS state key is deleted | 30-day deletion window; deletion denied in the key policy except for the break-glass admin; versioned state bucket |
| Two environments in one account collide | Account-wide resources live in the `account` unit; names include the environment |
| A bad change reaches `staging` without review | The `staging` job runs only after the `developer` apply and its smoke test pass; the pull request plan shows the `staging` changes before merge |
| A unit's `mock_outputs` hide an error | Mocks only for `validate` and `plan`; the first real `apply` per environment runs in dependency order |
| Terragrunt or OpenTofu changes behavior | Versions pinned in `.tool-versions`; updates come as their own PRs |

## Decisions

- `developer` runs in the staging account. `production` runs in its own
  account.
- Both accounts use the same region.
- On merge, `staging` applies automatically after `developer`. `production`
  waits for a reviewer.
- No environment is running yet: no state migration.
- CI runs every plan and apply. The only manual step is the account
  bootstrap.
- No imgproxy Lambda function. Magento resizes the catalog images itself
  (`view.xml`), and a Magento module converts and compresses them (WebP) when
  they are created. CloudFront serves `/media/*` from the private S3 media
  bucket through OAC. The module is outside this repository. The
  infrastructure gives the ECS task role write access to the media bucket.
