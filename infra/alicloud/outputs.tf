output "vpc_id" {
  value = alicloud_vpc.platform.id
}

output "vswitch_ids" {
  value = { for key, subnet in alicloud_vswitch.nodes : key => subnet.id }
}

output "ack_cluster_id" {
  value = alicloud_cs_managed_kubernetes.platform.id
}

output "database_instance_ids" {
  value = { for key, instance in alicloud_drds_polardbx_instance.databases : key => instance.id }
}

output "redis_endpoints" {
  value = { for key, instance in alicloud_redis_tair_instance.caches : key => instance.connection_domain }
}

output "kafka_tls_endpoint" {
  value = alicloud_alikafka_instance.events.ssl_domain_endpoint
}

output "buckets" {
  value = { for key, bucket in alicloud_oss_bucket.buckets : key => bucket.id }
}
