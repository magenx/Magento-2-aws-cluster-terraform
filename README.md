## Magento 2 [auto scaling](https://aws.amazon.com/autoscaling/) ECS cluster with Terraform on AWS cloud only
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

## 📖 ECS webstack custom configuration and Auto Scaling management
NGINX is optimized and fully supported on the latest generation of 64-bit ARM Servers utilizing the architecture. PHP using socket connection.

[**Amazon Linux ECS Optimized** ARM](https://aws.amazon.com/marketplace/pp/prodview-wc4bbpw5gappowhich), will be supported for the next 5 years. Includes support for ECS and the very latest ARM-based server systems powered by certified 64-bit processors.
Develop and deploy at scale. Webstack delivers top performance on ARM.

[**AWS Systems Manager**](https://aws.amazon.com/systems-manager/) is an AWS service that you can use to view and control your infrastructure on AWS. Using the Systems Manager console, you can view operational data from multiple AWS EC2 instances and automate operational tasks across your AWS resources. Systems Manager helps you maintain security and compliance. No SSH connections from outside, no need to track passwords and private keys. If you are familiar with shell scripting, yaml and json syntax, create SSM Documents, this is the easiest and most complete way to send instructions to an instance to perform common automated configuration tasks and even run scripts after the instance starts. From default stack optimization to changing any application and service settings.

<br />

## Developer documentation to read:
``` 
https://devdocs.magento.com/
https://docs.aws.amazon.com/index.html
https://www.terraform.io/docs/
https://aws.amazon.com/cloudshell/
```
<br />

The terraform configuration language and all the files in this repository are intuitively simple and straightforward. They are written in simple text and functions that any beginner can understand. Terraform deployment with zero dependency, no prerequisites, no need to install additional software, no programming required.  
  
The idea was to create a full-fledged turnkey infrastructure, with deeper settings, so that any ecommerce manager could deploy it and immediately use it for his brand.

<br />

# :rocket: Deployment into isolated VPC:
The infrastructure is a set of OpenTofu modules (`modules/`) that Terragrunt runs as units (`units/`), one state per
unit, with the staging and production AWS accounts under `live/`. Tool versions are pinned in `.tool-versions`.

- Account bootstrap, environments and safety checks: [live/README.md](live/README.md)
- Settings of an environment: `live/<account>/<environment>/config.yaml`
- Plan and migration status: [docs/MIGRATION_TERRAGRUNT_OPENTOFU.md](docs/MIGRATION_TERRAGRUNT_OPENTOFU.md)

```
  cd live/staging-account/developer
  terragrunt stack run -- plan
```

❗ Before the first apply, fill in the placeholders (`account_id`, `region`) and, without a Route 53 hosted zone, add
the certificate validation records from the foundation unit outputs and wait for the certificates to be issued.

<br />

## Complete setup:
 `2` ecs autoscaling groups with launch templates configuration
 `2` ecs target groups for load balancer (varnish)   
 `1` ecr repository
 `1` load internal balancers with listeners / rules  
 `1` rds/aurora databases multi AZ option  
 `1` opensearch domain for Magento catalog search  
 `2` redis elasticache cluster for sessions and cache  
 `1` rabbitmq broker to manage queue messages  
 `4` s3 buckets for [releases], [media], [system], and [logs] (with access policy)    
 `1` cloudfront distribution with [s3] and [alb vpc origin]  
 `1` s3 endpoin  
 `1` efs file system for shared folders, with mount target per AZ  
 `1` sns topic default subscription to receive email alerts  
 `1` ses user access details for smtp module  
 
 >resources are grouped into a virtual network, VPC dedicated to your brand  
 >the settings initially imply a large store, and are designed for huge traffic.  
 >services are clustered and replicated thus ready for failover.
 
##
- [x] Deployment into isolated Virtual Private Cloud
- [x] Autoscaling policy per each group
- [x] Managed with [Systems Manager](https://aws.amazon.com/systems-manager/) agent
- [x] Instance Profile assigned to simplify management
- [x] Create and use ssm documents and EventBridge rules to automate tasks
- [x] Simple Email Service authentication for SMTP Magento module
- [x] CloudWatch agent configured to stream logs
- [x] All Magento files managed with git only
- [x] Configuration settings saved in Parameter Store
- [x] Live shop in production mode / read-only 
- [x] Security groups configured for every service and instances
- [x] Lambda images optimization with imgproxy
- [x] Enhanced security in AWS
- [x] AWS WAF Protection rules  
  
## 💰 Infracost - shows cloud infrastructure cost estimates:
```
infracost breakdown --path .
INFO Autodetected 1 Terraform project across 1 root module
INFO Found Terraform project main at directory .

Project: main

OVERALL TOTAL       **$681.87 

──────────────────────────────────
294 cloud resources were detected:
∙ 50 were estimated
∙ 238 were free
∙ 6 are not supported
```
> ** conditionally approximate price per month of this infrastructure.  

<br/>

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
- [x] Event driven CodeBuild
- [X] DevOps with local docker environment - https://github.com/magenx/Magento-2-docker-configuration 
   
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
- [x] Write a review https://trustpilot.com/review/www.magenx.com  
  
❤️ Opensource  

<sub>[Magento 2 on the AWS Cloud: Quick Start Deployment](https://www.magenx.com/blog/post/adobe-commerce-cloud-alternative-infrastructure-as-code-terraform-configuration.html)</sub>
