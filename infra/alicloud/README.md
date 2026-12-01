# 阿里云基础设施定义

固定使用 `aliyun/alicloud 2.3.0`，已通过该版本 provider 的 `terraform validate`。本目录只生成可审查的基础设施计划，实际资源尚未创建。

资源包括一个 VPC、三组节点 vSwitch、三组 Pod vSwitch、ACK Pro、三类分别跨三个可用区的节点池、三套 PolarDB-X 企业版三可用区实例、三套用途隔离的 Tair 集群、托管 Kafka 与五个 topic、四个私有 ZRS OSS bucket。公网管理员端口未开放。

```bash
terraform init -backend=false
terraform fmt -check
terraform validate
cp terraform.tfvars.example terraform.tfvars
# Fill supported zones, instance classes, ACK version, key pair and unique bucket names.
# Supply Alibaba authentication through workload identity or the standard provider environment.
# Supply TF_VAR_redis_password through an approved secret source.
terraform plan -out=production.tfplan
```

`terraform.tfvars.example` 中的 `REPLACE_*` 是必须填写的实际账号参数，不能直接用于创建资源。首次计划前，启用 ACK/PolarDB-X/Kafka/OSS/Tair 的账号服务权限并确认三个可用区对选定规格均可售。ACK 默认创建 NAT Gateway，会产生云资源费用。

远端 Terraform state 应放入团队管理的加密、有版本管理和访问控制的 backend。当前不写死 bucket、锁或账号信息。`.terraform.lock.hcl` 已包含 provider 签名校验和锁定信息。

Tair 密码通过 Terraform 1.11 的 ephemeral 变量和 provider write-only 字段传递，不进入 state。数据库、OSS 等持久资源启用删除保护或 `prevent_destroy`，计划中的任何迁移和删除均需要结合数据恢复策略评估。

PolarDB-X 的数据库用户、TLS 启用、备份策略、跨地域 DTS 同步，以及托管 Kafka 的 TLS/SASL 端点与实际副本布局，需要在选定账号和产品版本上完成配置并验收。Kafka 的 topic 配置要求 min ISR 为 2；实例服务层需要确认实际 RF=3 和跨区副本分布。实例创建成功不等于高可用验收完成。

生产 Elasticsearch、ClickHouse、Flink workspace 的资源定义在 `data-services.tf`。填写对应 `search`、`analytics`、`stream_processing` 变量后纳入计划，默认 null。它们创建基础运行环境，业务索引、分析表和 Flink 作业按要求留白。CDN 域名与证书、KMS SecretStore 等按 `deploy/contracts/external-services.yaml` 交接。

参考的 provider 资源文档如下。

- https://registry.terraform.io/providers/aliyun/alicloud/2.3.0/docs/resources/cs_managed_kubernetes
- https://registry.terraform.io/providers/aliyun/alicloud/2.3.0/docs/resources/drds_polardbx_instance
- https://registry.terraform.io/providers/aliyun/alicloud/2.3.0/docs/resources/redis_tair_instance
- https://registry.terraform.io/providers/aliyun/alicloud/2.3.0/docs/resources/alikafka_instance
- https://registry.terraform.io/providers/aliyun/alicloud/2.3.0/docs/resources/oss_bucket
