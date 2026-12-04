////////////////////////////////////////////////////////////[ VPC ]///////////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Public, private and database subnets with EC2 NAT instances (magenx/vpc), and an S3 gateway endpoint.
# The module names its resources after `project`, so it gets name_prefix: developer and staging share an account.
# Known limits of magenx/vpc 1.2.0; fixes are prepared for the module but not released (bump the version then):
#   - the SSM document "EC2NATSetup" has a fixed name: a second environment in the same account and region fails;
#   - the NAT security group admits all traffic from 0.0.0.0/0; the VPC CIDR is enough;
#   - an unused interface endpoint security group with open egress, and public IPs on launch in public subnets.
# Flow logs are not part of the module: see flow_logs.tf.
# # ---------------------------------------------------------------------------------------------------------------------#
module "vpc" {
  source  = "magenx/vpc/aws"
  version = "1.2.0"

  project                   = local.name_prefix
  cidr_block                = var.vpc.cidr_block
  availability_zone_total   = var.vpc.availability_zone_total
  create_database_subnet    = var.vpc.create_database_subnet
  enable_dns_support        = var.vpc.enable_dns_support
  enable_dns_hostnames      = var.vpc.enable_dns_hostnames
  instance_tenancy          = var.vpc.instance_tenancy
  exclude_zone_ids          = var.vpc.exclude_zone_ids
  nat_gateway_single        = var.nat_gateway.single
  nat_gateway_instance_type = var.nat_gateway.instance_type
  nat_gateway_volume_size   = var.nat_gateway.volume_size
  ami_owner                 = var.nat_gateway.ami_owner
  ami_image                 = var.nat_gateway.ami_image
}
