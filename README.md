## Magento 2 [auto scaling](https://aws.amazon.com/autoscaling/) ECS cluster with OpenTofu and Terragrunt on AWS cloud only
> Deploy a full-scale secure and flexible e-commerce infrastructure based on Magento 2 in a matter of seconds.  
> Enterprise-grade solution for companies of all sizes, B2B B2C, providing the best customer experience.  

<img src="https://user-images.githubusercontent.com/1591200/117845471-7abda280-b278-11eb-8c88-db3fa307ae40.jpeg" width="155" height="105"> <img src="https://user-images.githubusercontent.com/1591200/117845982-edc71900-b278-11eb-81ec-e19465f1344c.jpeg" width="140" height="130"> <img src="https://user-images.githubusercontent.com/1591200/118028531-158ead80-b35b-11eb-8957-636de16ada34.png" width="235" height="140">
<img src="https://user-images.githubusercontent.com/1591200/130320410-91749ce8-5af1-4802-af25-ffb36e7ded98.png" width="105" height="120">

<br />

## AWS Graviton3 Processor - Enabling the best performance in EC2:
![aws-graviton3](https://user-images.githubusercontent.com/1591200/117844857-f0753e80-b277-11eb-9d27-fe8eacdf6c19.png)  
  
> [Amazon EC2 C7g instances upgrade](https://aws.amazon.com/ec2/instance-types/c7g/)  
> Best price performance for compute-intensive workloads in Amazon EC2  
  
<br />

## ❓ Why we need Adobe Commerce Cloud alternative:
The biggest issue is that ACC pricing based on GMV % and AOV %, you overpay up to 80%, while the bill between Adobe and AWS remains at a minimum. With this approach, you invest money in the development of a third-party business, but not your own.
Why spend so much money without having control over your business in the cloud?
Configuring your own infrastructure these days is the most profitable way. You manage the resources, you have a complete overview how it works and you have full control over the money invested in your own infrastructure. At any time you can make changes to both infrastructure and application design without thinking about restrictions, 3rd party platform limitations and unforeseen costs. There are no hidden bills and payments for excess resources, which, as a result, you will not need.  

Adobe Commerce Cloud has lots of technical problems due to the fact that many services compete on the same server and share the processor time, memory, network and I/O. Bad architectural solution using monolitic servers, not cloud native solution, that was not made specifically for Magento, but adapted in rush using many wrappers, with manual pseudo scaling and 48 hours to 5 days to accept and deploy new settings.

```
Obviously, PaaS intermediaries also use AWS Cloud. But concealing its cheap solutions with a marketing, 
trying to hook you up on a dodgy contract and making you pay 10 times more.
``` 
<img align="right" width="500" src="https://user-images.githubusercontent.com/1591200/130331243-03e6097a-c380-4586-b380-cbc733237d93.png">

## AWS cloud account pros:
- [x] Open source Magento
- [x] Pay as You Go
- [x] Transparent billing
- [x] No draconian contracts
- [x] No sudden overage charges
- [x] No hardware restrictions
- [x] No services limitations
- [x] No hidden bottlenecks
- [x] No time waste for [support tickets](https://devdocs.magento.com/cloud/project/services.html) 
  
  
&nbsp;  
  
**Amazon Web Services** offers an ecommerce cloud computing solutions to small and large businesses that want a flexible, secured, highly scalable infrastructure. All the technologies online retailers need to manage growth—instantly. With technologies like automatic scaling compute resources, networking, storage, content distribution, and a PCI-compliant environment, retailers can always provide great customer experiences and capitalize on growth opportunities.  

**The biggest benefits of using your own AWS Cloud account**: [Reserved Instances](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/ec2-reserved-instances.html)  
Reserved Instances provide you with significant savings on your Amazon EC2 costs compared to On-Demand Instance pricing. With Savings Plans, you make a commitment to a consistent usage amount, measured in USD per hour. This provides you with the flexibility to use the instance configurations that best meet your needs and continue to save money. 

<br />

## 🏗️ Architecture

```mermaid
flowchart LR
  viewer([Visitors]) --> cf[CloudFront + AWS WAF]
  cf -- "/media/*" --> media[(S3 media bucket)]
  cf -- "pages, /static/*" --> alb[Internal ALB<br/>VPC origin]
  alb --> varnish[Varnish<br/>ECS service]
  varnish -- "nginx:80<br/>Service Connect" --> backend[nginx + php-fpm<br/>ECS service]
  backend -- "varnish:80 purge" --> varnish
  cron[Magento cron<br/>ECS service] --> data
  backend --> data[(Aurora MySQL · Valkey<br/>OpenSearch · RabbitMQ)]
  backend --> efs[(EFS: releases, current)]
  backend -- "remote storage" --> media
  upload([release .tar.gz]) --> releases[(S3 releases)] --> eb[EventBridge] --> cb[CodeBuild]
  cb --> efs
  cb -- "setup:upgrade task,<br/>redeploy" --> backend
```

- **Edge.** CloudFront serves `/media/*` from the private media bucket (origin access control) and sends pages and
  `/static/*` to an internal ALB through a CloudFront VPC origin: the ALB has no public address and admits only the
  CloudFront origin-facing prefix list. AWS WAF (managed rules, rate limits, country and IP lists) protects the
  distribution, with security headers on every response.
- **Compute.** ECS on EC2 with Graviton (ARM64) instances: one Auto Scaling group and capacity provider per fleet
  (`varnish`, `backend`), Spot above an on-demand base, IMDSv2 only, the ECS-optimized AMI resolved at launch.
  Services run the images of [Magento 2 docker configuration](https://github.com/magenx/Magento-2-docker-configuration)
  from ECR: Varnish; nginx and php-fpm in one task; Magento cron; the Magento CLI as a one-off task.
- **Media.** Magento remote storage (`aws-s3`) writes catalog and CMS media to S3; CloudFront serves it.
  No container shares a media volume.
- **Data.** Aurora MySQL (or RDS MySQL) with reader autoscaling, ElastiCache Valkey for sessions and cache,
  OpenSearch, Amazon MQ for RabbitMQ. Everything in private subnets, encrypted at rest and in transit, credentials
  in Secrets Manager.
- **Releases.** Uploading `<name>.tar.gz` to the releases bucket unpacks it on EFS, switches `public/current`
  atomically, runs `setup:upgrade` as an ECS task and redeploys the backend services. A failed upgrade switches back.
- **Operations.** CloudWatch alarms with the right dimensions for every service, SNS alerts, ECS Exec instead of SSH,
  NAT instances instead of NAT gateways, per-account budgets and cost anomaly alerts.

<br />

## 📁 Repository layout

```text
modules/      OpenTofu modules, one per unit, each with mocked tests (tofu test)
units/        Terragrunt units: which module, which config.yaml sections, which dependencies
live/         one directory per AWS account and environment
  root.hcl                            S3 backend, state encryption, providers
  staging-account/account.hcl         account ID, environments, budget
  staging-account/account/            account unit: state bucket and key, CI roles, cost alerts, CloudTrail, Access Analyzer
  staging-account/developer/          config.yaml + terragrunt.stack.hcl
  production-account/...
scripts/ci/   install the tools, checks, plan and apply, smoke test
.github/      pull request, deploy and drift workflows; setup-tools and aws-credentials actions; Dependabot
docs/         review, migration plan
```

Units of an environment, in dependency order:

| Unit | What it builds |
| --- | --- |
| `foundation` | KMS key, SNS topics, ACM certificates, WAF web ACL, SES, IAM roles |
| `network` | VPC, subnets, NAT instances, S3 gateway endpoint, VPC flow logs, every security group |
| `registry` | ECR repositories, the image push role for GitHub Actions |
| `storage` | S3 buckets (media, releases, backup, logs), EFS and access points |
| `data` | database, Valkey, OpenSearch, RabbitMQ, their secrets and alarms |
| `edge` | internal ALB, CloudFront, media bucket policy, Route 53 records |
| `compute` | ECS cluster, EC2 fleets, services, one-off tasks, autoscaling, alarms |
| `release` | CodeBuild release deployment from the releases bucket |

<br />

## ✅ Prerequisites

- Two AWS accounts: **staging** (holds `developer` and `staging`) and **production**, in one region.
- An administrator sign-in to each account for the one-time bootstrap.
- The tools pinned in [`.tool-versions`](.tool-versions) (OpenTofu, Terragrunt, Trivy, TFLint): `mise install`.
- The GitHub environments of [live/README.md](live/README.md#github-environments), with a required reviewer on
  `production`.
- A domain. With a Route 53 hosted zone (`route53_zone_id` in `config.yaml`) the certificate, DKIM and alias records
  are created; without one, add them by hand from the unit outputs.
- Container images built by [Magento 2 docker configuration](https://github.com/magenx/Magento-2-docker-configuration)
  for ARM64, pushed to this environment's ECR repositories.

<br />

## :rocket: First deployment

1. Set the GitHub repository variables listed in [`.env.example`](.env.example): `AWS_REGION`, `PROJECT_NAME` and,
   per account, `<PREFIX>_ACCOUNT_ID` and `<PREFIX>_ALERT_EMAILS`. CI skips an account without them, and a local run
   stops before calling AWS. Nothing about the installation is hard-coded in the files.
2. Review `live/<account>/account.hcl` (budget, scanning, audit) and `live/<account>/<environment>/config.yaml`
   (brand, domain, sizes).
3. Bootstrap each account once, as an administrator: state bucket, state key and CI roles
   ([live/README.md](live/README.md#bootstrap-an-account)).
4. Merge to `module`. CI applies the account units and the environments in dependency order.
5. Add the certificate validation records (`foundation` output `certificate_validation_records`) if the zone is not
   in Route 53, and wait until the certificates are issued.
6. Push the images to ECR, then re-run the deploy workflow: the ECS services start and the smoke test waits for them.
7. Upload the first release to the releases bucket, then run `catalog:images:resize` in the `magento` task after the
   first catalog import.

Plan an environment from a workstation:

```bash
cd live/staging-account/developer
terragrunt run --all -- plan
```

<br />

## 🚚 Releases

Build the Magento code (with `setup:di:compile` and static content) into `<name>.tar.gz` and upload it under
`release.key_prefix` to the releases bucket. EventBridge starts the release build:

1. unpack to `releases/<name>` on EFS and point `public/current` at it;
2. run `setup:upgrade --keep-generated` in the `magento` task (`release.setup`); on failure point `current` back and
   stop;
3. redeploy the backend services and keep the newest `release.keep_releases` releases.

Build results go to the devops SNS topic. Roll back by uploading the previous release again under a new name.

<br />

## 🔁 CI

GitHub Actions signs in with OIDC (`aws-actions/configure-aws-credentials`): no AWS keys or other secrets are stored in GitHub.

| Workflow | When | What |
| --- | --- | --- |
| `pull-request.yml` | pull request to `module` | fmt, TFLint, module tests, Trivy, ShellCheck; plans of `developer` and `staging`, summarized in a comment |
| `deploy.yml` | merge to `module` | apply `developer`, smoke test; apply `staging`, smoke test; plan `production`, apply after approval |
| `drift.yml` | weekly | plan every environment; drift fails the job |

Production plans never run on pull requests: a plan can read the secrets in the state. Run the same checks locally
with `scripts/ci/check.sh`.

<br />

## ➕ Adding an environment or an account

**Environment** (for example `staging` in the staging account):

1. Copy `live/staging-account/developer/` to `live/staging-account/staging/` and edit `config.yaml`.
2. Add the name to `environments` in `live/staging-account/account.hcl`, so the CI roles trust it.
3. Create the GitHub environments `staging` and `staging-plan`.
4. `developer`, `staging` and `production` already have jobs in `deploy.yml` and `drift.yml`; add a job for any other
   name.

**Account**: create `live/<name>-account/account.hcl` and `account/terragrunt.hcl` like the existing ones, bootstrap it,
then add its environments as above. Resource names carry the environment, so two environments share an account
without collisions; account-wide resources live in the account unit only.

<br />

## 💰 Sizing and cost

Every size is a setting in `config.yaml`. The main cost drivers and the developer values:

| Component | Setting | developer | Production direction |
| --- | --- | --- | --- |
| ECS instances | `ecs.fleet`, `asg.instance_requirements`, `asg.spot` | t4g, 1 to 2 Varnish, 2 to 6 backend, Spot above the base | more on-demand base, `asg.multi_az` |
| Database | `database.instance_class`, `autoscaling` | `db.t3.medium`, 1 reader at most | larger class, `multi_az`, `deletion_protection` |
| Valkey | `cache.clusters.*.node_type` | `cache.t4g.micro`, 1 node each | 2 nodes, `multi_az` |
| OpenSearch | `search.instance_type`, `instance_count` | `t3.small.search`, 1 node | 2 or more nodes, `multi_az` |
| RabbitMQ | `mq.host_instance_type`, `deployment_mode` | `mq.t3.micro`, single | `CLUSTER_MULTI_AZ` |
| NAT | `nat_gateway.single`, `instance_type` | one `t4g.nano` | one per zone |
| CloudFront | `cloudfront.price_class` | `PriceClass_100` | by audience |

Prices change by region and over time, so this repository states no total. Estimate an environment with
[Infracost](https://www.infracost.io/), which reads Terragrunt configurations, and keep the account budget alert
(`budget_limit_amount`) as the guard.

<br />

## 🔒 Security

- No public compute or data endpoints: the ALB is internal, reachable only through CloudFront.
- WAF managed rules, SQL injection rules, rate limits, logging with redacted credentials.
- KMS encryption for state, logs, EBS, EFS, secrets and queues; TLS to every data store; IMDSv2 only.
- Secrets in Secrets Manager, read by ECS at task start; OpenTofu state and plans encrypted with KMS.
- Least-privilege task roles per fleet; CI roles per account, trusted by GitHub environment.
- CloudTrail in every region (management events, log file validation, one year in S3) and IAM Access Analyzer per account, with findings by email.
- Trivy and TFLint on every pull request.

<br />

## Developer documentation to read:
```
https://experienceleague.adobe.com/en/docs/commerce-operations/installation-guide/overview
https://docs.aws.amazon.com/index.html
https://opentofu.org/docs/
https://terragrunt.gruntwork.io/docs/
```

<br />

## :hammer_and_wrench: Magento 2 development | source code:  
https://github.com/magenx/Magento-2-server-installation
> Replaced over 200+ useless modules. Minimal Magento 2 package can be extended anytime.
> modules configuration here: https://github.com/magenx/Magento-2-server-installation/blob/master/composer_replace  
   
   
**Performance and security enhancements**
- Faster backend and frontend from 14% upto 50%
- Better memory management upto 15%
- Easy deployments
- Less dependencies
- Zero maintenance
- Low security risks

<br />

## CI/CD scenario:
[Magento 2 deployment pipeline](https://github.com/magenx/Magento-2-deployment-pipeline) - Fully automated Magento 2 development and deployment pipeline with code review, composer check and pre-release => release workflow | MVP  
  [ just create your own repository, add your magento files, copy only .github folder to your reposity, it will auto init ]
- [x] Event driven CodeBuild release deployment
- [X] Container images and local docker environment - https://github.com/magenx/Magento-2-docker-configuration 
   
<br />
   
## :e-mail: Contact us for installation and support:
We can launch this project for your store in a short time. Many big retailers have already migrated to this architecture.
- [x] Open an issue to help make it better.
- [x] Send a private message on [Linkedin](https://www.linkedin.com/in/deniszokov/)  
    
<br />
    
## :heart_eyes_cat: Support the project  
This takes time and research. You can use this for free. But its not free to create it.
If you are using this project, there are few ways you can support it:
- [x] Star and sharing the project
- [x] Open an issue to help make it better
  
❤️ Opensource  

<sub>[Magento 2 on the AWS Cloud: Quick Start Deployment](https://www.magenx.com/blog/post/adobe-commerce-cloud-alternative-infrastructure-as-code-terraform-configuration.html)</sub>
