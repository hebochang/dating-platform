# 99相亲服务端架构

五个服务代码仓库各构建一个镜像，交付 10 个可独立部署的进程。`dating-shared` 维护 RPC 协议和共用组件，`dating-platform` 管理部署和基础设施。各进程分别配置凭据、资源、探针、依赖和副本数。客户端从 app-api 和 ws-gateway 接入。管理审核从独立的 admin-api 接入。

```mermaid
flowchart LR
  mobile[React Native] --> edge[APISIX]
  edge --> app[app-api]
  edge --> ws[ws-gateway]
  ops[内部管理端] --> admin[admin-api]
  app --> acc[account-rpc]
  app --> ig[interaction-rpc]
  app --> ver[verification-rpc]
  ws --> ig
  admin --> ver
  acc -. 领域事务 .-> sql[(分域 MySQL / PolarDB-X)]
  ver -. 领域事务 .-> sql
  ig -. 领域事务 .-> sql
  sql --> relay[outbox-relay]
  relay --> kafka[(Kafka)]
  kafka -. 业务处理器预留 .-> workers[通知 / 索引 / 分析]
  workers -. 投影 .-> derived[(Elasticsearch / ClickHouse)]
```

实线表示已经提供的接入和平台路径，虚线表示后续实现业务时的接点。原生开发模式只启动应用进程，Outbox 可在接入数据库和 Kafka 后单独启用。

| 边界 | 负责的数据或接口 | 扩展位置 |
|---|---|---|
| account | 验证码、登录与刷新会话 | `dating-account/internal/account` |
| profile、discovery | 个人资料、发现候选人 | `dating-account/internal/profile`、`discovery` |
| interaction、inbox | 喜欢、匹配关系、拉黑、消息写入、会话与历史读取 | `dating-interaction/internal/interaction`、`inbox` |
| game | 双人房间、答题指令、房间快照 | `dating-interaction/internal/game` |
| verification、moderation | 认证申请、状态、举报与后台审核 | `dating-verification/internal/verification`、`moderation` |
| 可靠事件 | 事务追加、租约、发布确认、重试、消费去重 | `dating-workers/internal/events`、`dating-platform/migrations` |

### 事务和实时数据

- 领域写入和事件追加应共用一个 MySQL 事务。每个写库独立运行指向该库的 relay。Kafka 使用聚合键分区，重复投递靠消费收据去重。多个 relay 并行时，依赖顺序的业务需要校验聚合序号。详见[事件机制](events.md)。
- WS 完成 JWT 首帧认证、连接上限、心跳、消息大小限制、到期断连和优雅关闭。当前指令为请求与响应。后续实现聊天时，由 interaction 分配会话序号并持久化，inbox 按游标补消息。跨节点投递需要接入 presence Redis 和通知消费者，断线重连从持久化历史恢复。
- 双人游戏的房间状态、动作去重、超时回收和跨节点通知位于 game 与通知边界。Redis 可放有 TTL 的房间缓存，持久状态与游戏规则由后续业务实现维护。
- 头像和资料媒体使用私有 OSS，公开图片按审核结果通过 CDN 提供。实名认证与学历查询凭据由 verification 持有，证件与第三方回调的业务接入仍待实现。
- 生产规划将 Redis 按资料缓存、在线状态和限流隔离。Kafka 为索引与分析提供独立消费进度。Elasticsearch 承载发现页查询投影，Flink 与 ClickHouse 承载聚合统计。当前仓库的本地 data profile 可启动相应组件。

### 访问控制和可观测性

网关验证用户 JWT 后传递调用者身份、请求 ID 和幂等键。管理入口使用独立签名密钥、受众与角色校验。生产 RPC 双向验证证书并校验服务令牌。管理审核 RPC 另外要求调用方证书中的服务身份为 admin-api。领域上线时补充资源级权限，包括会话成员、房间成员和审核范围。写操作的幂等键已到达 RPC，业务执行结果的持久化去重留给领域事务。

每个进程独立暴露存活、就绪和指标。长连接额外输出 `dating_ws_connections`。就绪探针检查已启用的依赖。网关只要有可用 RPC 后端即可继续接收流量，某个 RPC 进程不可用时，指向其他健康进程的路由可继续工作。RPC 接入保留超时、负载均衡和 Prometheus 中间件。脚手架阶段关闭会把预期 501 计为故障的默认熔断器，业务上线时应按实际故障码重新启用。业务请求体和令牌不写入访问日志。

### 容量验收

以下是初始验收目标。容量由接口耗时、报文大小、写入放大、流量分布、峰值时长和故障时的冗余共同决定。

| 场景 | 设计目标 | 验收指标 |
|---|---:|---|
| 活跃用户与 HTTP | 100 万 DAU，峰值 5 万请求/秒 | 分路由成功率、P95/P99、限流率、下游饱和度 |
| WebSocket | 50 万同时在线 | 每连接内存、网关连接分布、断连和重连速度 |
| 消息写入 | 每秒 1 万条 | 提交延迟、去重、会话序号连续性、outbox 最老未投递时长 |
| 双人小游戏 | 同时 2 万间房、每秒 2000 个动作 | 分区热点、动作重复与乱序、恢复耗时 |

先用 `scripts/load/http.js` 检查网关到 account-rpc 发现接口 的开销。运行应用后，在装有 k6 的开发机使用 `ACCESS_TOKEN="$(make -s token)" k6 run scripts/load/http.js`，默认每秒 10 次请求、持续 30 秒。测试以 501 和统一错误体判断链路连通。领域实现上线后替换成功判定，构造不同用户、分页、防重键和真实尺寸报文，分别压测 HTTP、长连接、持久写与消费积压。记录单副本容量和压测器实际发送率，再计算各可用区副本数。

容量计算示例：若实测每个 WS Pod 在目标延迟和内存下可稳定维持 1.5 万条连接，三个可用区均匀放置 51 个 Pod，在失去一个可用区后，余下 34 个 Pod 的连接容量为 51 万。还需实测连接重建速率和带宽。CPU 扩容对空闲长连接反应有限，应同时监控连接数，提前扩容。

### 故障恢复与发布

- 在主地域内分三个可用区部署，使用拓扑分散、滚动更新、PDB、就绪探针。滚动时先摘除接入流量再关闭连接，客户端带抖动重连、携带游标恢复。
- 同地域演练应覆盖单 Pod 重启、一个可用区退出、Kafka 不可用、数据库切主和重复投递。记录恢复前后的消息条数、重试延迟、死信或失败行，以及消费者进度。
- 跨地域按温备设计。备用地域使用独立网络、证书、集群和存储。需在实际账号配置数据库复制或备份恢复、OSS 跨地域复制、镜像同步、Kafka 回放窗口和流量切换。切换前隔离旧主写入，从已确认的恢复点接管，再重建索引与缓存。以故障演练记录验收 RPO/RTO。
- 生产选型采用阿里云 ACK，云资源与部署物详见 `infra/alicloud` 和 `deploy`。示例值需替换为实际地域、域名、镜像、密钥和服务端点。
