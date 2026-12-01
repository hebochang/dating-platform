variable "search" {
  type = object({
    version     = string
    data_spec   = string
    master_spec = string
    kibana_spec = string
    disk_gb     = number
  })
  default     = null
  description = "Set to provision a private three-zone managed Elasticsearch cluster. SKUs must be available in the region."
}

variable "search_password" {
  type        = string
  default     = null
  sensitive   = true
  ephemeral   = true
  description = "Elasticsearch account password supplied to its write-only field when search is configured."
}

variable "search_password_version" {
  type    = number
  default = 1
}

resource "alicloud_elasticsearch_instance" "search" {
  count                         = var.search == null ? 0 : 1
  description                   = "${var.name}-search"
  vswitch_id                    = alicloud_vswitch.nodes["0"].id
  version                       = var.search.version
  payment_type                  = "PayAsYouGo"
  zone_count                    = 3
  password_wo                   = var.search_password
  password_wo_version           = var.search_password_version
  protocol                      = "HTTPS"
  enable_public                 = false
  enable_kibana_public_network  = false
  enable_kibana_private_network = true
  private_whitelist             = [var.vpc_cidr]
  kibana_private_whitelist      = [var.vpc_cidr]
  tags                          = local.tags

  data_node_configuration {
    amount    = 3
    spec      = var.search.data_spec
    disk      = var.search.disk_gb
    disk_type = "cloud_essd"
  }
  master_configuration {
    amount    = 3
    spec      = var.search.master_spec
    disk      = 20
    disk_type = "cloud_essd"
  }
  kibana_configuration {
    amount = 1
    spec   = var.search.kibana_spec
    disk   = 20
  }
  lifecycle { prevent_destroy = true }
}

variable "analytics" {
  type = object({
    class      = string
    groups     = number
    storage_gb = number
  })
  default     = null
  description = "Set to provision private managed ClickHouse HighAvailability 25.3. Class must be an available C/LC SKU."
}

resource "alicloud_click_house_db_cluster" "analytics" {
  count                      = var.analytics == null ? 0 : 1
  db_cluster_description     = "${var.name}-analytics"
  db_cluster_version         = "25.3"
  category                   = "HighAvailability"
  db_cluster_class           = var.analytics.class
  db_cluster_network_type    = "vpc"
  db_node_group_count        = var.analytics.groups
  db_node_storage            = tostring(var.analytics.storage_gb)
  payment_type               = "PayAsYouGo"
  storage_type               = "cloud_essd"
  vpc_id                     = alicloud_vpc.platform.id
  vswitch_id                 = alicloud_vswitch.nodes["0"].id
  zone_id                    = var.zones[0].id
  allocate_public_connection = false

  dynamic "multi_zone_vswitch_list" {
    for_each = { for index, zone in var.zones : tostring(index) => zone if index > 0 }
    content {
      zone_id    = multi_zone_vswitch_list.value.id
      vswitch_id = alicloud_vswitch.nodes[multi_zone_vswitch_list.key].id
    }
  }
  db_cluster_access_white_list {
    db_cluster_ip_array_name = "dating-vpc"
    security_ip_list         = var.vpc_cidr
  }
  lifecycle { prevent_destroy = true }
}

variable "stream_processing" {
  type = object({
    cpu       = number
    memory_gb = number
  })
  default     = null
  description = "Set to provision a managed Flink workspace backed by the private checkpoint bucket. Business jobs are intentionally absent."
}

resource "alicloud_realtime_compute_vvp_instance" "stream_processing" {
  count             = var.stream_processing == null ? 0 : 1
  vvp_instance_name = "${var.name}-flink"
  vpc_id            = alicloud_vpc.platform.id
  vswitch_ids       = [for zone in alicloud_vswitch.nodes : zone.id]
  payment_type      = "PayAsYouGo"
  tags              = local.tags

  storage {
    oss { bucket = alicloud_oss_bucket.buckets["backups"].id }
  }
  default_namespace_resource_spec {
    cpu       = var.stream_processing.cpu
    memory_gb = var.stream_processing.memory_gb
  }
  lifecycle { prevent_destroy = true }
}

output "search_instance_id" {
  value = try(alicloud_elasticsearch_instance.search[0].id, null)
}

output "analytics_cluster_id" {
  value = try(alicloud_click_house_db_cluster.analytics[0].id, null)
}

output "flink_workspace_id" {
  value = try(alicloud_realtime_compute_vvp_instance.stream_processing[0].id, null)
}
