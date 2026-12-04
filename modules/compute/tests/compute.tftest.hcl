# Mocked tests: no AWS credentials needed. Run with `tofu test` in modules/compute.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111111111111:role/mock" }
  }
  mock_resource "aws_iam_instance_profile" {
    defaults = { arn = "arn:aws:iam::111111111111:instance-profile/mock" }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0" }
  }
  mock_resource "aws_autoscaling_group" {
    defaults = { arn = "arn:aws:autoscaling:eu-west-1:111111111111:autoScalingGroup:00000000-0000-0000-0000-000000000000:autoScalingGroupName/mock" }
  }
  mock_resource "aws_ecs_cluster" {
    defaults = { arn = "arn:aws:ecs:eu-west-1:111111111111:cluster/magenx-cloud-developer" }
  }
  mock_resource "aws_ecs_task_definition" {
    defaults = { arn = "arn:aws:ecs:eu-west-1:111111111111:task-definition/mock:1" }
  }
  mock_resource "aws_service_discovery_http_namespace" {
    defaults = { arn = "arn:aws:servicediscovery:eu-west-1:111111111111:namespace/ns-mock" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:eu-west-1:111111111111:log-group:mock" }
  }
}

variables {
  project     = "magenx-cloud"
  environment = "developer"
  asg = {
    instance_requirements = { vcpu_min = 2, vcpu_max = 4, memory_mib_min = 4096, memory_mib_max = 8192 }
    spot                  = true
  }
  fleets = {
    varnish = {}
    backend = { min_size = 2, max_size = 6 }
  }
  services = {
    varnish = {
      kind            = "varnish"
      cpu             = 1024
      memory          = 1536
      load_balancer   = { container = "varnish", port = 80 }
      service_connect = { container = "varnish", port = 80, alias = "varnish" }
      containers = {
        varnish = {
          image   = "varnish"
          port    = 80
          command = ["-F", "-a", ":80", "-f", "/etc/varnish/default.vcl", "-s", "malloc,768M"]
          tmpfs   = { "/var/lib/varnish/varnishd" = { size = 256, mount_options = ["exec", "noatime"] } }
        }
      }
    }
    backend = {
      kind            = "backend"
      cpu             = 2048
      memory          = 3072
      desired_count   = 2
      min_count       = 2
      max_count       = 6
      service_connect = { container = "nginx", port = 80, alias = "nginx" }
      containers = {
        nginx = {
          image      = "nginx"
          port       = 80
          mount_efs  = true
          depends_on = { php = "START" }
          tmpfs      = { "/tmp" = { size = 64 }, "/var/cache/nginx" = { size = 256 } }
        }
        php = {
          image      = "php"
          app        = true
          mount_efs  = true
          entrypoint = ["php-fpm", "-F"]
          tmpfs      = { "/tmp" = { size = 256 } }
        }
      }
    }
    cron = {
      kind   = "backend"
      cpu    = 512
      memory = 1024
      containers = {
        cron = {
          image      = "cron"
          app        = true
          mount_efs  = true
          entrypoint = ["/usr/local/bin/supercronic"]
          command    = ["/opt/magenx/magento/crontab"]
        }
      }
    }
  }
  tasks = {
    magento = {
      kind       = "backend"
      cpu        = 1024
      memory     = 2048
      containers = { magento = { image = "magento", app = true, mount_efs = true } }
    }
  }
  alarms = {
    cpu = { metric_name = "CPUUtilization", comparison_operator = "GreaterThanThreshold", statistic = "Average", threshold = 85 }
  }
  app_root        = "/opt/magenx/magento"
  brand           = "magenx"
  domain          = "developer.magenx.cloud"
  app_environment = { ADMIN_PATH = "admin_mock" }
  media_bucket    = "magenx-cloud-developer-media"
  kms_key_arn     = "arn:aws:kms:eu-west-1:111111111111:key/00000000-0000-0000-0000-000000000000"
  alarm_topic_arn = "arn:aws:sns:eu-west-1:111111111111:magenx-cloud-developer-devops"
  smtp_secret_arn = "arn:aws:secretsmanager:eu-west-1:111111111111:secret:magenx-cloud-developer/ses-smtp-AbCdEf"
  roles = {
    task      = { varnish = "arn:aws:iam::111111111111:role/magenx-cloud-developer-varnish-task", backend = "arn:aws:iam::111111111111:role/magenx-cloud-developer-backend-task" }
    execution = { varnish = "arn:aws:iam::111111111111:role/magenx-cloud-developer-varnish-execution", backend = "arn:aws:iam::111111111111:role/magenx-cloud-developer-backend-execution" }
  }
  network = {
    private_subnet_ids        = ["subnet-a", "subnet-b"]
    primary_private_subnet_id = "subnet-a"
    security_group_ids        = { varnish = "sg-varnish", backend = "sg-backend", ecs_instances = "sg-instances" }
  }
  repository_urls = {
    for name in ["php", "nginx", "varnish", "cron", "magento"] : name => "111111111111.dkr.ecr.eu-west-1.amazonaws.com/magenx-cloud-developer/${name}"
  }
  efs = {
    id = "fs-00000000"
    access_points = {
      public = { id = "fsap-public", read_only = true }
      shared = { id = "fsap-shared", read_only = false }
    }
  }
  target_group_arn      = "arn:aws:elasticloadbalancing:eu-west-1:111111111111:targetgroup/magenx-cloud-developer-varnish/0123456789abcdef"
  container_environment = { MARIADB_HOST = "db.example", VALKEY_CACHE_HOST = "cache.example" }
  container_secrets     = { MARIADB_PASSWORD = "arn:aws:secretsmanager:eu-west-1:111111111111:secret:magenx-cloud-developer/database-AbCdEf:password::" }
}

run "services" {
  command = apply

  assert {
    condition     = aws_ecs_cluster.this.name == "magenx-cloud-developer" && toset(keys(aws_ecs_capacity_provider.this)) == toset(["varnish", "backend"])
    error_message = "One cluster per environment, one capacity provider per fleet."
  }
  assert {
    condition     = aws_launch_template.this["backend"].image_id == "resolve:ssm:/aws/service/ecs/optimized-ami/amazon-linux-2023/arm64/recommended/image_id"
    error_message = "R15: the AMI resolves at launch, so plans do not drift."
  }
  assert {
    condition     = one(one(aws_autoscaling_group.this["backend"].instance_refresh).preferences).scale_in_protected_instances == "Refresh"
    error_message = "R15: instance refresh replaces the protected instances."
  }
  assert {
    condition     = one(aws_launch_template.this["backend"].metadata_options).http_tokens == "required" && strcontains(base64decode(aws_launch_template.this["backend"].user_data), "ECS_AWSVPC_BLOCK_IMDS=true")
    error_message = "IMDSv2 only, and tasks cannot reach the instance credentials."
  }
  assert {
    condition = (
      one(one(aws_autoscaling_group.this["backend"].mixed_instances_policy).instances_distribution).on_demand_base_capacity == 2 &&
      one(one(aws_autoscaling_group.this["backend"].mixed_instances_policy).instances_distribution).on_demand_percentage_above_base_capacity == 0
    )
    error_message = "Spot above an on-demand base of min_size."
  }
  assert {
    condition     = one(aws_ecs_service.this["varnish"].load_balancer).target_group_arn == var.target_group_arn && one(aws_ecs_service.this["varnish"].load_balancer).container_name == "varnish"
    error_message = "Varnish sits behind the ALB."
  }
  assert {
    condition = (
      one(one(one(aws_ecs_service.this["varnish"].service_connect_configuration).service).client_alias).dns_name == "varnish" &&
      one(one(aws_ecs_service.this["backend"].service_connect_configuration).service).port_name == "nginx" &&
      one(one(one(aws_ecs_service.this["backend"].service_connect_configuration).service).client_alias).dns_name == "nginx"
    )
    error_message = "R1: Varnish reaches nginx as nginx:80; Magento purges Varnish as varnish:80."
  }
  assert {
    condition     = one(aws_ecs_service.this["cron"].service_connect_configuration).enabled && length(one(aws_ecs_service.this["cron"].service_connect_configuration).service) == 0 && length(aws_ecs_service.this["cron"].load_balancer) == 0
    error_message = "cron is a Service Connect client (cache purges) and serves nothing."
  }
  assert {
    condition     = aws_ecs_service.this["cron"].deployment_maximum_percent == 100 && aws_ecs_service.this["backend"].deployment_minimum_healthy_percent == 100
    error_message = "cron never runs twice; web services replace tasks without downtime."
  }
  assert {
    condition     = [for container in jsondecode(aws_ecs_task_definition.this["backend"].container_definitions) : container.name] == ["nginx", "php"]
    error_message = "The backend task runs nginx and php-fpm side by side."
  }
  assert {
    condition = (
      jsondecode(aws_ecs_task_definition.this["backend"].container_definitions)[0].dependsOn == [{ containerName = "php", condition = "START" }] &&
      jsondecode(aws_ecs_task_definition.this["backend"].container_definitions)[0].image == "111111111111.dkr.ecr.eu-west-1.amazonaws.com/magenx-cloud-developer/nginx:latest" &&
      jsondecode(aws_ecs_task_definition.this["backend"].container_definitions)[1].entryPoint == ["php-fpm", "-F"]
    )
    error_message = "Containers take their image, entrypoint and start order from the service."
  }
  assert {
    condition     = jsondecode(aws_ecs_task_definition.this["cron"].container_definitions)[0].command == ["/opt/magenx/magento/crontab"]
    error_message = "R18: the cron service runs the image crontab."
  }
  assert {
    condition     = toset([for variable in jsondecode(aws_ecs_task_definition.this["varnish"].container_definitions)[0].environment : variable.name]) == toset(["PROJECT", "ENVIRONMENT", "BRAND", "DOMAIN"])
    error_message = "R5: Varnish gets PROJECT, BRAND and DOMAIN, and nothing from the data unit."
  }
  assert {
    condition     = toset([for variable in jsondecode(aws_ecs_task_definition.this["backend"].container_definitions)[0].environment : variable.name]) == toset(["PROJECT", "ENVIRONMENT", "BRAND", "DOMAIN", "MAGENTO_ROOT_PATH", "CURRENT_SYMLINK"])
    error_message = "nginx gets the paths but no data hosts."
  }
  assert {
    condition = {
      for variable in jsondecode(aws_ecs_task_definition.this["backend"].container_definitions)[1].environment : variable.name => variable.value
      if startswith(variable.name, "REMOTE_STORAGE_") || contains(["MARIADB_HOST", "ADMIN_PATH", "MAGENTO_ROOT_PATH"], variable.name)
      } == {
      REMOTE_STORAGE_DRIVER = "aws-s3"
      REMOTE_STORAGE_BUCKET = "magenx-cloud-developer-media"
      REMOTE_STORAGE_REGION = "eu-west-1"
      MARIADB_HOST          = "db.example"
      ADMIN_PATH            = "admin_mock"
      MAGENTO_ROOT_PATH     = "/opt/magenx/magento"
    }
    error_message = "php gets the data hosts, app_environment and Magento remote storage on the media bucket."
  }
  assert {
    condition = toset([for secret in jsondecode(aws_ecs_task_definition.this["backend"].container_definitions)[1].secrets : secret.name]) == toset([
      "MARIADB_PASSWORD", "SMTP_HOST", "SMTP_PORT", "SMTP_USER", "SMTP_PASSWORD",
    ]) && length(jsondecode(aws_ecs_task_definition.this["backend"].container_definitions)[0].secrets) == 0
    error_message = "R6: app containers get the data secrets and the SMTP credentials; nginx gets none."
  }
  assert {
    condition = (
      [for mount in jsondecode(aws_ecs_task_definition.this["backend"].container_definitions)[1].mountPoints : "${mount.containerPath}:${mount.readOnly}"] == ["/opt/magenx/magento/public:true", "/opt/magenx/magento/shared:false"] &&
      jsondecode(aws_ecs_task_definition.this["backend"].container_definitions)[1].workingDirectory == "/opt/magenx/magento/public/current"
    )
    error_message = "mount_efs containers mount the access points under app_root and work in the current release."
  }
  assert {
    condition     = length(aws_ecs_task_definition.this["varnish"].volume) == 0 && length(jsondecode(aws_ecs_task_definition.this["varnish"].container_definitions)[0].mountPoints) == 0
    error_message = "Varnish mounts nothing."
  }
  assert {
    condition     = alltrue([for volume in aws_ecs_task_definition.this["backend"].volume : one(volume.efs_volume_configuration).transit_encryption == "ENABLED" && one(one(volume.efs_volume_configuration).authorization_config).iam == "ENABLED"])
    error_message = "R4: EFS over TLS with the task role."
  }
  assert {
    condition     = !can(jsondecode(aws_ecs_task_definition.this["varnish"].container_definitions)[0].memory) && aws_ecs_task_definition.this["varnish"].memory == "1536"
    error_message = "Limits on the task only, so the Service Connect proxy fits."
  }
  assert {
    condition     = toset(keys(aws_ecs_service.this)) == toset(["varnish", "backend", "cron"]) && aws_ecs_task_definition.this["magento"].family == "magenx-cloud-developer-magento"
    error_message = "Tasks get a task definition and no service."
  }
  assert {
    condition = jsonencode(output.one_off_tasks["magento"]) == jsonencode({
      family             = "magenx-cloud-developer-magento"
      capacity_provider  = "magenx-cloud-developer-backend"
      subnet_ids         = ["subnet-a"]
      security_group_id  = "sg-backend"
      task_role_arn      = "arn:aws:iam::111111111111:role/magenx-cloud-developer-backend-task"
      execution_role_arn = "arn:aws:iam::111111111111:role/magenx-cloud-developer-backend-execution"
    })
    error_message = "one_off_tasks carries what run-task needs."
  }
  assert {
    condition     = toset(keys(aws_appautoscaling_target.service)) == toset(["backend"])
    error_message = "Only services with max_count above min_count scale."
  }
  assert {
    condition     = length(aws_cloudwatch_metric_alarm.service) == 3 && aws_cloudwatch_metric_alarm.service["cron-cpu"].dimensions == tomap({ ClusterName = "magenx-cloud-developer", ServiceName = "cron" })
    error_message = "R14: one alarm per service with ClusterName and ServiceName."
  }
}

run "single_type_on_demand" {
  command = apply

  variables {
    asg             = {}
    smtp_secret_arn = null
    cluster         = { cpu_architecture = "X86_64" }
    fleets          = { varnish = { instance_type = "t3.medium" }, backend = { instance_type = "t3.large" } }
  }

  assert {
    condition     = length(aws_autoscaling_group.this["backend"].mixed_instances_policy) == 0 && aws_launch_template.this["backend"].instance_type == "t3.large"
    error_message = "Without instance_requirements, the fleet uses one instance type."
  }
  assert {
    condition     = aws_launch_template.this["backend"].image_id == "resolve:ssm:/aws/service/ecs/optimized-ami/amazon-linux-2023/recommended/image_id"
    error_message = "x86_64 uses the x86_64 AMI parameter."
  }
  assert {
    condition     = !contains([for secret in jsondecode(aws_ecs_task_definition.this["backend"].container_definitions)[1].secrets : secret.name], "SMTP_PASSWORD")
    error_message = "No SMTP secrets without the SMTP user."
  }
}

run "rejects_bad_asg" {
  command = plan

  variables {
    asg = { spot = true }
  }

  expect_failures = [var.asg]
}

run "rejects_bad_services" {
  command = plan

  variables {
    services = {
      web = {
        kind            = "backend"
        cpu             = 256
        memory          = 512
        service_connect = { container = "nginx", port = 8080, alias = "nginx" }
        containers = {
          nginx = { image = "apache", port = 80, essential = false, depends_on = { fpm = "START" } }
        }
      }
    }
  }

  expect_failures = [var.services]
}

run "rejects_bad_tasks" {
  command = plan

  variables {
    tasks = {
      cron = { kind = "backend", cpu = 256, memory = 512, containers = { magento = { image = "magento" } } }
    }
  }

  expect_failures = [var.tasks]
}

run "rejects_unknown_fleet" {
  command = plan

  variables {
    fleets = { varnish = {}, php = {} }
  }

  expect_failures = [var.fleets]
}
