# 部署骨架

本目录提供 10 个可独立部署进程的配置、Docker Compose、Kubernetes Helm chart、GitOps 入口、内部 mTLS 证书和外部密钥接入示例。5 个业务仓库分别提供自己的 Linux 镜像，每个进程有独立的部署和配置。账号密码登录使用账号服务和核心 MySQL，微信登录还使用微信开放平台，后台消费者默认暂停。

## 启动全套服务

在项目根目录执行 `bash deploy/local-stack.sh up`。脚本复用已有凭据和数据卷，通过本机 Go 工具链构建 5 个模块镜像和 Kafka 主题初始化镜像。将 7 个仓库按仓库名平放在同一父目录，并在父目录配置 Go workspace（见仓库首页）。它启动所有 Compose profile，应用三个数据库的事件表迁移，配置 APISIX 路由并等待端到端检查通过。完整检查使用 Python 3 和 Node.js 22+。全量模式使用 App 直连端口 18084，可用 `DATING_APP_PORT` 覆盖。

- `bash deploy/local-stack.sh status` 显示所有容器。Kafka 主题初始化为一次性作业，成功后的状态为 Exited (0)。
- `bash deploy/local-stack.sh check` 检查持续运行的容器、所有应用就绪探针、指标采集、数据组件以及通过 APISIX 的 HTTP 和 WS 请求。
- `bash deploy/local-stack.sh token` 输出 15 分钟有效的本地 Docker 用户令牌。
- `bash deploy/local-stack.sh stop` 停止本项目容器并保留数据卷。

全量模式开启 RPC 数据库连接、资料/发现/游戏缓存、核心库 Outbox Relay 和 OTLP 追踪。通知、索引、分析三个业务消费者在等待各自的业务实现。当前容量参数面向本机空闲联调。多组件同时跑业务负载时需重新配置资源。

Compose 项目名沿用 `dating-app-server`，现有命名卷、容器和端口属于同一套环境。在使用过原项目的机器上，首次启动前将原来 `deploy/.env` 以 0600 权限放入本仓库的 `deploy/.env`，可继续使用卷中的数据库账户和密码。该文件已列入 Git 忽略规则。

## 按组运行

在 `dating-platform` 仓库根目录执行以下命令。Compose 从相邻仓库构建镜像，使用支持 additional_contexts 的 Docker Compose（2.17+）和 BuildKit。`.env` 使用随机本地凭证，脚本发现已有文件时保留它。

```bash
bash deploy/setup-local-env.sh
docker compose --env-file deploy/.env -f deploy/compose.yaml --profile apps up --build -d
```

App API 默认使用宿主机端口 8080。如果它已被占用，可在运行 Compose 前执行 `export DATING_APP_PORT=18084`。之后从本机访问 App API 使用 18084，容器之间仍通过 `app-api:8080` 通信。

| Profile | 内容 | 启动用途 |
| --- | --- | --- |
| `apps` | App API、Admin API、WebSocket、3 个 RPC 服务 | 无外部数据库的业务接口占位验证 |
| `workers` | outbox、通知、索引、分析进程 | 管理端点和进程生命周期验证，任务默认关闭 |
| `infra` | MySQL、Redis、Kafka、SeaweedFS S3 | 真实存储与事件集成测试 |
| `edge` | APISIX、etcd | HTTP 路由、WebSocket 升级、入口限流 |
| `observability` | OTel、Prometheus、Grafana、Loki、Tempo | 观测链路 |
| `data` | Elasticsearch、ClickHouse、Flink | 搜索、分析、流处理开发环境 |

先按需要启用 profile。整套本地参考栈的资源占用显著高于单进程开发，建议完整运行环境至少准备 16 GB 内存。8 GB Mac 可使用原生服务骨架或只启用 `infra` 中的指定服务。

```bash
docker compose --env-file deploy/.env -f deploy/compose.yaml --profile infra up -d
docker compose --env-file deploy/.env -f deploy/compose.yaml --profile edge up -d
bash deploy/setup-local-routes.sh
```

本地入口如下。

| 地址 | 用途 |
| --- | --- |
| `http://127.0.0.1:8080` | App API |
| `http://127.0.0.1:8083` | Admin API，独立 JWT audience |
| `ws://127.0.0.1:8082/v1/ws` | WebSocket 直连 |
| `http://127.0.0.1:9080/v1/*` | APISIX HTTP 入口 |
| `ws://127.0.0.1:9080/v1/ws` | APISIX WebSocket 入口，优先级 100 |
| `http://127.0.0.1:9091/readyz` | App API 基础设施就绪状态 |
| `http://127.0.0.1:13000` | Grafana |
| `http://127.0.0.1:19090` | Prometheus |
| `http://127.0.0.1:19001` | SeaweedFS 文件服务控制台 |
| `http://127.0.0.1:18088` | Flink 控制台 |

MySQL 初始化三个本地逻辑库。首次启动之后才修改 `init.sql`，不会重新执行初始化，需要通过迁移操作补齐。删除 Compose volume 会删除本地持久数据。

本地对象存储采用 SeaweedFS 的 S3 接口，端口 19000，access key 为 `localadmin`，secret key 为 `.env` 中的 `OBJECT_STORAGE_PASSWORD`。原计划 MinIO 镜像在验证时无法匿名拉取，因此选用已验证存在 ARM64/AMD64 manifest 的官方 SeaweedFS 镜像。生产对象存储仍为 OSS。

应用配置位于 `local/configs`。将某个服务的 `Dependencies.*.Enabled` 改为 `true` 才会连接相应依赖。数据库 DSN 与密码从环境读取。真实 outbox worker 还需要先应用事件基础设施迁移，再启用 MySQL、Kafka 和 `Worker.Enabled`。通知、推荐、分析消费者在业务处理器完成前保持关闭。

`setup-local-certs.sh` 可生成七天有效的本地 CA 和每个服务的双用途证书，文件写入被忽略的 `.certs`。它用于本机 mTLS 验证。生产使用受管理 CA 或 cert-manager，证书包含服务短名和 Kubernetes DNS 名。

## Kubernetes

应用 chart 位于 `charts/dating-platform`。默认使用三副本、PDB、跨可用区拓扑分布、HPA、只读根文件系统、非 root 用户、管理端口探针、Prometheus 注解和 namespace 级 NetworkPolicy。RPC 使用 Headless Service 与 go-zero Kubernetes EndpointSlice 服务发现。

节点池标签采用 `workload.class=api|realtime|worker`，与 Terraform 节点池对应。每个角色分布在三个可用区。若开发集群没有这些标签，先为其节点添加所需标签或通过环境 chart 覆盖节点选择。

```bash
helm lint deploy/charts/dating-platform
helm template dating deploy/charts/dating-platform -n dating \
  --set-string images.account.repository=registry.example.com/dating/dating-account \
  --set-string images.account.tag=ACCOUNT_COMMIT_SHA
```

镜像映射与本地镜像名如下。

| 模块镜像 | Kubernetes 工作负载 |
| --- | --- |
| `dating-account:local` | `account-rpc` |
| `dating-interaction:local` | `interaction-rpc` |
| `dating-verification:local` | `verification-rpc` |
| `dating-gateway:local` | `app-api`、`admin-api`、`ws-gateway` |
| `dating-workers:local` | `outbox-relay`、`notification-worker`、`index-worker`、`analytics-worker` |

发布时，把每个仓库构建的镜像推到私有 registry，在环境 values 文件中填写 `images.<模块>.repository` 和 `images.<模块>.tag`。同模块进程默认使用同一个版本。仅发布 WebSocket 进程时，在该环境 values 文件加入下面的覆盖，保留其他工作负载当前版本，再通过 Helm 或 Argo CD 应用配置。

```yaml
workloads:
  ws-gateway:
    image:
      repository: registry.example.com/dating/dating-gateway
      tag: "NEW_GATEWAY_COMMIT_SHA"
```

生产依赖地址、证书和密钥由环境决定。chart 默认使用 `Mode: pro` 并启用 RPC mTLS，部署前必须提供以下资源。

- `dating-runtime-secrets`，含 APP JWT、RPC service token，以及需要启用的依赖凭证。
- `dating-admin-secrets`，含独立 ADMIN JWT 和 RPC service token。
- 微信移动应用登录从 `dating-wechat-oauth` 读取 `WECHAT_APP_ID`、`WECHAT_APP_SECRET`，这两个键仅注入 account-rpc。account-rpc 通过 `dating-runtime-secrets` 读取与 app-api 一致的 `APP_JWT_SECRET`、`MYSQL_DSN`。在 `dating_core` 依次应用账号迁移 `000002` 和 `000003` 并设置 `workloads.account-rpc.mysqlEnabled=true`。账号 Pod 需要通过 HTTPS 访问 `api.weixin.qq.com`。限制公网出站时，在 `networkPolicy.accountHTTPSCIDRs` 填入允许的微信出站目的地址段，或通过集群的域名出站策略放行。
- 升级已有微信账号库时，先暂停 account-rpc 的账号写入，再在 `dating_core` 运行 `migrations/000003_password_account.up.sql` 并部署新版 account-rpc。该迁移回填原有用户 ID，将既有会话的外键改为指向通用账号表。运行中的旧版 account-rpc 只会创建微信身份，因此迁移完成后应由新版承接写入。回退到仅支持微信的版本时，先暂停账号写入，再运行 `000003_password_account.down.sql`。若已创建密码账号，回退脚本会报错并保留数据，此时使用兼容两种账号的版本。
- 用户名注册与密码登录可通过 `make dev-account` 在本地使用 MySQL 联调。
- Docker 全套联调时，将微信配置加入 `deploy/.env` 后运行全量启动脚本。开发机采用本地 Go 运行时执行 `make dev-wechat`。
- `dating-interaction-secrets`，含 RPC service token 和三个数据库连接串。互动写入使用 `MYSQL_DSN`，收件箱使用核心库的 `INBOX_MYSQL_DSN`，游戏使用 `GAME_MYSQL_DSN`。
- 每个进程的 `<process>-tls` Secret，包含 `ca.crt`、`tls.crt`、`tls.key`。可启用 `tls.createCertificates` 由 cert-manager 创建。
- 已配置的私有数据库、Redis TLS 和 Kafka TLS/SASL 端点。MySQL DSN 需包含 `tls=true` 或经审核的自定义 CA 配置。

生产网关路由和 TLS CRD 示例在 `edge/`。公共控制器部署在 `ingress` namespace，管理控制器部署在 `operations` namespace，使用两个独立 ingress class。管理域由私网负载均衡或企业接入网暴露。替换域名、证书 Secret、LB 可信源地址后使用。入口 IP 限流的阈值是初始配置，应根据 NAT 用户分布及压测调整。

`rollouts.enabled` 需要 Argo Rollouts CRD/controller；`keda.enabled` 需要 KEDA 和已有 Kafka TriggerAuthentication；`serviceMonitor.enabled` 需要 Prometheus Operator；证书自动创建需要 cert-manager。默认关闭这些可选 CRD，以便基础 chart 独立渲染。通知、索引和分析消费者完成业务实现后，再启用其 Kafka lag 自动扩容。

`values-capacity-target.yaml` 是容量规划覆盖文件，将 WebSocket 基线提升至 48 副本，每实例连接上限 20,000，最多 120 副本。失去一个可用区后理论连接上限仍为 64 万。该上限只是连接配额，实际能力还取决于节点、TLS、消息速率和慢客户端，必须通过容量测试验收。当前 HPA 以 CPU 为基础；正式运营需要结合连接数、队列积压和握手速率设置监控及扩容策略。

## 观测链路

Prometheus 抓取服务的 9393 端口。OTel Collector 接收 OTLP trace/log/metric，并转发到 Tempo、Loki 和 Prometheus exporter。启用应用的 `Telemetry` 后产生链路。stdout 结构化日志的采集由生产环境日志代理负责，本地 Collector 的 logs receiver 可用于显式 OTLP 日志源。

默认告警检查进程失联。业务 SLO 指标、消息延迟、outbox 最老等待时间等需要结合具体处理器和仪表盘补齐；部署默认值没有声称已完成百万 DAU 压测。

## 验证与交付边界

`bash deploy/validate.sh` 验证所有 Compose profile 的语法，并渲染基础 chart 和开启所有可选 CRD 的 chart。`go test ./deploy` 使用真实运行时配置解析器加载全部本地配置。

`infra/alicloud` 提供可通过 Terraform provider schema 校验的 VPC、ACK、节点池、PolarDB-X、Tair、Kafka、Topic 和 OSS 资源定义。服务实际创建取决于账号授权、配额、地域可售规格以及计划审核。当前仓库未向任何云账号创建资源。

Elasticsearch、ClickHouse、Flink 同时提供本地运行定义与 `infra/alicloud/data-services.tf` 中的可选生产资源。创建后需将实际端点接入环境配置。CDN 域名和私有回源、KMS SecretStore、微信登录与实名/学历/审核/推送的外部账号列在 `contracts/external-services.yaml`。业务索引、分析表、Flink 作业及认证、审核、推送等厂商接口等待相应业务实现。

GitOps 示例在 `gitops/application.example.yaml`，需替换仓库地址、不可变 commit、镜像仓库和环境参数。生产部署的先后顺序为基础网络与托管数据服务、集群插件与密钥/证书、数据库迁移、业务服务、边缘入口、观测与故障演练。

`addons/applications.example.yaml` 提供已固定 Helm chart 版本的 APISIX、Prometheus/Grafana、Loki、Tempo 和 OTel Argo CD Application。它们需要平台团队的 Argo CD 权限、可用存储类和对象存储配置。该扩展清单完成了 YAML 编写，未执行上游 chart 的云端安装或运行验收。Loki/Tempo 的 S3 endpoint 与 bucket 使用显式占位，需提供实际兼容存储及 Secret 后部署。

## 验证 WebSocket 聊天投递

完整本地环境运行 `bash deploy/local-stack.sh up`。它会初始化 Cassandra 的 `dating_chat` keyspace、创建 Kafka 主题、执行 CQL 迁移并启动 `chat-projector`。单代理 Kafka 和单节点 Cassandra 仅用于本机联调。

**自建集群部署**需要先在同一地域的独立故障域放置 Kafka 和 Cassandra 副本。Kafka 三个主题为 `dating.chat.commands.v1`、`dating.chat.accepted.v1`、`dating.chat.inbox.v1`。设置副本数 3、`min.insync.replicas=2`，关闭非同步副本选主。收件箱游标使用账号所在分区的 offset，生产者的哈希算法和该主题分区数必须保持稳定。扩充分区需创建新版本主题并迁移游标。为 Cassandra 创建使用 NetworkTopologyStrategy 的 keyspace，每个活动数据中心配置三个副本，并在 `dating_chat` 执行 `local/chat/accept.cql` 和 `local/chat/schema.cql`。写入和读取使用 LOCAL_QUORUM；单地域写入部署才能沿用这一顺序和故障边界。

在 Helm 环境配置中启用 Kafka、Redis、互动服务的 MySQL 依赖以及 `workloads.chat-projector.workerEnabled`。通过 `dating-interaction-secrets` 提供 `CHAT_KAFKA_BROKERS`、`CHAT_CASSANDRA_HOSTS`，以及 Cassandra 身份验证所需的 `CHAT_CASSANDRA_USER`、`CHAT_CASSANDRA_PASSWORD`、`CHAT_CASSANDRA_CA`（挂载的可信 CA 文件路径）。Kafka 配置与该 broker 列表应指向同一集群。WS 网关通过 Redis 接收账号通知，客户端使用公开的 WSS 域名。切换写入前先应用所有迁移并下线旧版互动写入实例；已有 MySQL 聊天历史继续可读。一旦启用新写入，后续启动都要启用同一 Kafka 与 Cassandra 数据集。

两个 Kafka 消费组为 `dating-chat-commands-v1` 和 `dating-chat-projection-v1`。互动服务周期性检查各分区积压，达到 `CHAT_MAX_PARTITION_LAG`（默认每分区 100 万条）或无法确认进度时，客户端收到可重试错误。设置该阈值时须结合实际消息大小、峰值、磁盘余量和恢复速度。持续监控最旧未消费记录年龄、磁盘可用空间和同步副本数；日志保留期应覆盖最长故障加追平时间。运行中若消费者逼近保留期，需要延长保留并补充可用存储，直至恢复。单机测试无法验收跨故障域持久性。

消息服务启动后，从 `dating-platform` 运行 `node scripts/chat-delivery-smoke.mjs`。脚本在本地栈创建两个独立的测试账号，覆盖消息发送和推送、漏确认重发、重连续传、重复发送和已读回执。测试记录保留在本地数据卷中。

默认 App API 为 `http://127.0.0.1:18080`，两个设备都连接 `ws://127.0.0.1:18082/v1/ws`。如端口不同，设置 `LOCAL_CHAT_API_URL` 和 `LOCAL_CHAT_SENDER_WS`。验证跨网关时，将 `LOCAL_CHAT_RECEIVER_WS` 指向另一个网关副本。

将 `LOCAL_CHAT_PROJECTOR` 设置为本地正在运行的 `chat-projector` 容器名，可以同时验证投递恢复。脚本在双方建立连接后停止该容器，确认发送方仍能收到接受结果，再启动容器并等待原消息推送到仍在线的接收方。若中途检测失败，脚本也会尝试恢复该容器。

### 小规模负载探针

运行 `node scripts/chat-delivery-smoke.mjs --load` 可在同一套端点上测量并行聊天。默认创建 4 对匹配账号，持续 10 秒，每秒计划发送 4 条消息。分别设置 `LOCAL_CHAT_LOAD_PAIRS`、`LOCAL_CHAT_LOAD_SECONDS`、`LOCAL_CHAT_LOAD_RATE` 可调整这些值。探针按会话轮流发送并持续确认收件。

输出记录计划发送、实际发送、已接受、实际收到、重投和会话序号缺口，并提供接受和收件延迟的 P95、P99。观察窗口从发出命令起算，发送结束后再等最多 15 秒收集剩余响应和消息。探针默认连接本地端口。访问指定的其他测试端点时设置 `LOCAL_CHAT_ALLOW_REMOTE=1`。负载模式不操作容器，测试数据保留在目标环境。
