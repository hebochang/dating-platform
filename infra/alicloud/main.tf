locals {
  tags  = { Project = "99xiangqin", Environment = "production", ManagedBy = "terraform" }
  zones = { for index, zone in var.zones : tostring(index) => zone }
  pools = {
    for pair in setproduct(["api", "realtime", "worker"], ["0", "1", "2"]) :
    "${pair[0]}-${pair[1]}" => { role = pair[0], zone = pair[1] }
  }
}

resource "alicloud_vpc" "platform" {
  vpc_name   = var.name
  cidr_block = var.vpc_cidr
  tags       = local.tags
}

resource "alicloud_vswitch" "nodes" {
  for_each     = local.zones
  vpc_id       = alicloud_vpc.platform.id
  zone_id      = each.value.id
  cidr_block   = each.value.cidr
  vswitch_name = "${var.name}-nodes-${each.key}"
}

resource "alicloud_vswitch" "pods" {
  for_each     = local.zones
  vpc_id       = alicloud_vpc.platform.id
  zone_id      = each.value.id
  cidr_block   = var.pod_cidrs[tonumber(each.key)]
  vswitch_name = "${var.name}-pods-${each.key}"
}

resource "alicloud_security_group" "platform" {
  security_group_name = "${var.name}-private"
  vpc_id              = alicloud_vpc.platform.id
  tags                = local.tags
}

resource "alicloud_security_group_rule" "internal" {
  type              = "ingress"
  ip_protocol       = "all"
  nic_type          = "intranet"
  policy            = "accept"
  port_range        = "-1/-1"
  priority          = 1
  security_group_id = alicloud_security_group.platform.id
  cidr_ip           = var.vpc_cidr
}

resource "alicloud_cs_managed_kubernetes" "platform" {
  name                 = var.name
  version              = var.kubernetes_version
  cluster_spec         = "ack.pro.small"
  vswitch_ids          = [for zone in alicloud_vswitch.nodes : zone.id]
  pod_vswitch_ids      = [for zone in alicloud_vswitch.pods : zone.id]
  service_cidr         = "172.21.0.0/20"
  new_nat_gateway      = true
  slb_internet_enabled = false
  security_group_id    = alicloud_security_group.platform.id
  enable_rrsa          = true
  deletion_protection  = true
  tags                 = local.tags

  addons {
    name   = "terway-eniip"
    config = jsonencode({ NetworkPolicy = "true" })
  }
  addons { name = "csi-plugin" }
  addons { name = "csi-provisioner" }
}

resource "alicloud_cs_kubernetes_node_pool" "pools" {
  for_each              = local.pools
  cluster_id            = alicloud_cs_managed_kubernetes.platform.id
  node_pool_name        = "${var.name}-${each.key}"
  vswitch_ids           = [alicloud_vswitch.nodes[each.value.zone].id]
  instance_types        = var.node_pool_instance_types[each.value.role]
  desired_size          = var.nodes_per_pool_per_zone
  instance_charge_type  = "PostPaid"
  system_disk_category  = "cloud_essd"
  system_disk_size      = 120
  system_disk_encrypted = true
  key_name              = var.ssh_key_name
  tags                  = local.tags

  labels {
    key   = "workload.class"
    value = each.value.role
  }
  scaling_config {
    enable   = true
    min_size = var.nodes_per_pool_per_zone
    max_size = 30
  }
  management {
    enable       = true
    auto_repair  = true
    auto_upgrade = false
  }
}

resource "alicloud_drds_polardbx_instance" "databases" {
  for_each       = toset(["core", "interaction", "game"])
  description    = "${var.name}-${each.key}"
  topology_type  = "3azones"
  vpc_id         = alicloud_vpc.platform.id
  vswitch_id     = alicloud_vswitch.nodes["0"].id
  primary_zone   = var.zones[0].id
  secondary_zone = var.zones[1].id
  tertiary_zone  = var.zones[2].id
  cn_class       = var.database_cn_class
  dn_class       = var.database_dn_class
  cn_node_count  = var.database_cn_count
  dn_node_count  = var.database_dn_count
  engine_version = var.database_engine_version
  lifecycle { prevent_destroy = true }
}

resource "alicloud_redis_tair_instance" "caches" {
  for_each            = toset(["profile", "presence", "ratelimit"])
  tair_instance_name  = "${var.name}-${each.key}"
  payment_type        = "PayAsYouGo"
  instance_type       = "tair_scm"
  instance_class      = var.redis_instance_class
  shard_count         = 3
  zone_id             = var.zones[0].id
  secondary_zone_id   = var.zones[1].id
  vpc_id              = alicloud_vpc.platform.id
  vswitch_id          = alicloud_vswitch.nodes["0"].id
  security_ips        = var.vpc_cidr
  ssl_enabled         = "Enable"
  password_wo         = var.redis_password
  password_wo_version = var.redis_password_version
  tags                = local.tags
  lifecycle { prevent_destroy = true }
}

resource "alicloud_alikafka_instance" "events" {
  name                        = "${var.name}-events"
  deploy_type                 = 5
  paid_type                   = "PostPaid"
  spec_type                   = "professional"
  instance_type               = "alikafka"
  disk_type                   = 1
  disk_size                   = var.kafka_disk_gb
  io_max                      = var.kafka_io_max
  partition_num               = 512
  default_topic_partition_num = 96
  enable_auto_topic           = "disable"
  vpc_id                      = alicloud_vpc.platform.id
  vswitch_ids                 = [for zone in alicloud_vswitch.nodes : zone.id]
  selected_zones              = [for zone in var.zones : zone.id]
  security_group              = alicloud_security_group.platform.id
  config                      = jsonencode({ "kafka.log.retention.hours" = "168", "kafka.message.max.bytes" = "1048576" })
  tags                        = local.tags
  lifecycle { prevent_destroy = true }
}

resource "alicloud_alikafka_topic" "topics" {
  for_each      = toset(["dating.events", "dating.notifications", "dating.search", "dating.analytics", "dating.dead-letter"])
  instance_id   = alicloud_alikafka_instance.events.id
  topic         = each.key
  remark        = "99xiangqin versioned infrastructure topic"
  partition_num = each.key == "dating.dead-letter" ? 12 : 96
  configs       = jsonencode({ "min.insync.replicas" = "2", "retention.ms" = "604800000" })
}

resource "alicloud_oss_bucket" "buckets" {
  for_each        = var.bucket_names
  bucket          = each.value
  storage_class   = "Standard"
  redundancy_type = "ZRS"
  force_destroy   = false
  tags            = local.tags
  versioning { status = "Enabled" }
  lifecycle { prevent_destroy = true }
}

resource "alicloud_oss_bucket_public_access_block" "buckets" {
  for_each            = alicloud_oss_bucket.buckets
  bucket              = each.value.id
  block_public_access = true
}

resource "alicloud_oss_bucket_server_side_encryption" "buckets" {
  for_each      = alicloud_oss_bucket.buckets
  bucket        = each.value.id
  sse_algorithm = "AES256"
}
