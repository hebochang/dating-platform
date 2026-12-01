variable "region" {
  type        = string
  description = "Alibaba Cloud mainland region hosting the primary three-AZ platform."
  default     = "cn-hangzhou"
}

variable "name" {
  type        = string
  description = "Resource name prefix."
  default     = "dating-prod"
}

variable "zones" {
  type = list(object({
    id   = string
    cidr = string
  }))
  description = "Exactly three available zones and non-overlapping node subnet CIDRs."
  validation {
    condition     = length(var.zones) == 3 && length(distinct([for zone in var.zones : zone.id])) == 3
    error_message = "Select three distinct zones supported by all selected managed service tiers."
  }
}

variable "vpc_cidr" {
  type    = string
  default = "10.40.0.0/16"
}

variable "pod_cidrs" {
  type        = list(string)
  description = "Three non-overlapping pod-vSwitch CIDRs within the VPC, one per zone."
  default     = ["10.40.32.0/19", "10.40.64.0/19", "10.40.96.0/19"]
  validation {
    condition     = length(var.pod_cidrs) == 3
    error_message = "Provide exactly three pod CIDRs."
  }
}

variable "kubernetes_version" {
  type        = string
  description = "ACK-supported Kubernetes release confirmed in the chosen region."
}

variable "ssh_key_name" {
  type        = string
  description = "Existing ECS key pair name used for node recovery."
}

variable "node_pool_instance_types" {
  type = object({
    api      = list(string)
    realtime = list(string)
    worker   = list(string)
  })
  description = "Region-available ECS types for each isolated pool. Supply at least one per pool."
}

variable "nodes_per_pool_per_zone" {
  type        = number
  default     = 1
  description = "Initial nodes per role per zone. This is a deployment starting point, not a tested capacity claim."
  validation {
    condition     = var.nodes_per_pool_per_zone >= 1
    error_message = "Every role needs a node in each zone."
  }
}

variable "database_cn_class" {
  type        = string
  description = "PolarDB-X Enterprise compute SKU available in all selected zones."
}

variable "database_dn_class" {
  type        = string
  description = "PolarDB-X Enterprise storage SKU available in all selected zones."
}

variable "database_cn_count" {
  type    = number
  default = 2
}

variable "database_dn_count" {
  type    = number
  default = 2
}

variable "database_engine_version" {
  type        = string
  description = "MySQL-compatible PolarDB-X engine version from the selected SKU."
  default     = "8.0"
}

variable "redis_instance_class" {
  type        = string
  description = "Regional Tair SCM cluster SKU."
}

variable "redis_password" {
  type        = string
  sensitive   = true
  ephemeral   = true
  description = "Initial Tair password, passed through a write-only provider field."
}

variable "redis_password_version" {
  type        = number
  default     = 1
  description = "Increment to rotate redis_password."
}

variable "kafka_io_max" {
  type        = number
  description = "Managed Kafka throughput tier in MB/s, validated with the region quota."
  default     = 100
}

variable "kafka_disk_gb" {
  type    = number
  default = 2000
}

variable "bucket_names" {
  type = object({
    media      = string
    quarantine = string
    evidence   = string
    backups    = string
  })
  description = "Globally unique private OSS bucket names."
}
