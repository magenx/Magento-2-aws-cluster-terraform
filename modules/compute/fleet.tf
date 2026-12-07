/////////////////////////////////////////////////////////[ EC2 FLEETS ]//////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# One Auto Scaling group per fleet. The AMI is the ECS-optimized Amazon Linux 2023 image, resolved from its public
# SSM parameter when an instance launches: plans no longer change each time AWS publishes an AMI (R15), and an
# instance refresh picks up the newest one. Instance refresh also replaces scale-in protected instances, which
# managed termination protection sets on every instance that runs tasks (R15); managed draining moves the tasks.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  ami_parameter = "/aws/service/ecs/optimized-ami/amazon-linux-2023/${var.cluster.cpu_architecture == "ARM64" ? "arm64/" : ""}recommended/image_id"
  fleet_subnets = var.asg.multi_az ? var.network.private_subnet_ids : [var.network.primary_private_subnet_id]
}

data "aws_iam_policy_document" "instance_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "instance" {
  name               = "${local.name_prefix}-ecs-instance"
  description        = "${local.name_prefix}: ECS container instances"
  assume_role_policy = data.aws_iam_policy_document.instance_trust.json
}

resource "aws_iam_role_policy_attachment" "instance" {
  for_each   = toset(["service-role/AmazonEC2ContainerServiceforEC2Role", "AmazonSSMManagedInstanceCore"])
  role       = aws_iam_role.instance.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/${each.key}"
}

resource "aws_iam_instance_profile" "instance" {
  name = "${local.name_prefix}-ecs-instance"
  role = aws_iam_role.instance.name
}

resource "aws_launch_template" "this" {
  for_each               = var.fleets
  name                   = "${local.name_prefix}-${each.key}"
  description            = "${local.name_prefix}: ${each.key} container instances"
  image_id               = "resolve:ssm:${local.ami_parameter}"
  instance_type          = var.asg.instance_requirements == null ? each.value.instance_type : null
  vpc_security_group_ids = [var.network.security_group_ids["ecs_instances"]]
  ebs_optimized          = true
  update_default_version = true

  # Tasks use awsvpc, so blocking the instance metadata service keeps them from the instance role credentials.
  user_data = base64encode(<<-EOT
    #!/bin/bash
    cat >> /etc/ecs/ecs.config <<'CONFIG'
    ECS_CLUSTER=${local.name_prefix}
    ECS_AWSVPC_BLOCK_IMDS=true
    ECS_ENABLE_SPOT_INSTANCE_DRAINING=true
    ECS_CONTAINER_INSTANCE_TAGS={"Fleet":"${each.key}"}
    CONFIG
  EOT
  )

  iam_instance_profile {
    arn = aws_iam_instance_profile.instance.arn
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "disabled"
  }

  monitoring {
    enabled = true
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = each.value.volume_size
      volume_type           = "gp3"
      encrypted             = true
      kms_key_id            = var.kms_key_arn
      delete_on_termination = true
    }
  }

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${local.name_prefix}-${each.key}" }
  }
  tag_specifications {
    resource_type = "volume"
    tags          = { Name = "${local.name_prefix}-${each.key}" }
  }
}

resource "aws_autoscaling_group" "this" {
  for_each                = var.fleets
  name                    = "${local.name_prefix}-${each.key}"
  vpc_zone_identifier     = local.fleet_subnets
  min_size                = each.value.min_size
  max_size                = each.value.max_size
  health_check_type       = "EC2"
  protect_from_scale_in   = true
  capacity_rebalance      = var.asg.spot
  default_instance_warmup = var.asg.instance_warmup

  dynamic "launch_template" {
    for_each = var.asg.instance_requirements == null ? [1] : []
    content {
      id      = aws_launch_template.this[each.key].id
      version = aws_launch_template.this[each.key].latest_version
    }
  }

  dynamic "mixed_instances_policy" {
    for_each = var.asg.instance_requirements == null ? [] : [var.asg.instance_requirements]
    content {
      instances_distribution {
        on_demand_base_capacity                  = each.value.min_size
        on_demand_percentage_above_base_capacity = var.asg.spot ? 0 : 100
        spot_allocation_strategy                 = var.asg.spot_allocation_strategy
      }
      launch_template {
        launch_template_specification {
          launch_template_id = aws_launch_template.this[each.key].id
          version            = aws_launch_template.this[each.key].latest_version
        }
        override {
          instance_requirements {
            vcpu_count {
              min = mixed_instances_policy.value.vcpu_min
              max = mixed_instances_policy.value.vcpu_max
            }
            memory_mib {
              min = mixed_instances_policy.value.memory_mib_min
              max = mixed_instances_policy.value.memory_mib_max
            }
            burstable_performance = mixed_instances_policy.value.burstable_performance
            instance_generations  = mixed_instances_policy.value.instance_generations
            cpu_manufacturers     = var.cluster.cpu_architecture == "ARM64" ? ["amazon-web-services"] : ["intel", "amd"]
          }
        }
      }
    }
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage       = 50
      instance_warmup              = var.asg.instance_warmup
      scale_in_protected_instances = "Refresh"
      standby_instances            = "Terminate"
    }
  }

  tag {
    key                 = "AmazonECSManaged"
    value               = "true"
    propagate_at_launch = true
  }

  # ECS managed scaling sets the desired capacity.
  lifecycle {
    ignore_changes = [desired_capacity]
  }
}

resource "aws_autoscaling_notification" "this" {
  group_names = [for group in aws_autoscaling_group.this : group.name]
  notifications = [
    "autoscaling:EC2_INSTANCE_LAUNCH_ERROR",
    "autoscaling:EC2_INSTANCE_TERMINATE_ERROR",
  ]
  topic_arn = var.alarm_topic_arn
}
