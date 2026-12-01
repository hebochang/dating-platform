# 99 相亲服务端

7 个 Git 仓库放在同一层目录，分别提交和打版本。应用层有 10 个长期运行的 Go 进程。平台仓库提供本地联调工具、数据库迁移、Compose、Helm 和云基础设施配置。

| 仓库 | 代码职责 | 部署进程 |
| --- | --- | --- |
| dating-account | 账号、个人资料、发现推荐 | account-rpc |
| dating-interaction | 喜欢与匹配、收件箱与聊天、双人游戏 | interaction-rpc |
| dating-verification | 身份与学历认证、举报与审核 | verification-rpc |
| dating-gateway | 对外 HTTP、WebSocket、管理端 HTTP | app-api、ws-gateway、admin-api |
| dating-workers | 事件投递、通知、搜索索引、分析 | outbox-relay、notification-worker、index-worker、analytics-worker |
| dating-shared | Protobuf、HTTP 路由、OpenAPI、鉴权及服务启动公共代码 | 由其他仓库作为 Go module 引用 |
| dating-platform | 本地启动脚本、Compose、Helm、Terraform、数据库迁移 | 部署上述进程，另含一次性 kafka-init 工具 |

## 在电脑上与客户端联调

将 7 个仓库按表中的名称平放，进入 dating-platform。需要 Make、Python 3.9+ 和 macOS 或 Linux。脚本使用 Go 1.27.4，首次运行按需下载。

```sh
cd ~/Desktop/dating-backend/dating-platform
make dev-client
```

`make dev-client` 使用本机 Go 工具链构建 dating-account、dating-interaction、dating-gateway 三个模块，启动 `account-rpc`、`interaction-rpc`、`app-api` 和 `ws-gateway`。首次编译后会复用 Go 构建缓存。终端显示 Ready 后即可联调。另开终端进入同一目录，运行 `make smoke-client` 可检查账号和互动接口。安装 Node.js 22+ 后还会验证 WebSocket 聊天与游戏请求。

本地二进制已生成且代码未改动时，在同一目录执行 `python3 scripts/local.py dev --client` 可直接启动，跳过编译步骤。

按 Ctrl+C 可停止这四个进程。修改 Go 代码后，在启动终端按 Ctrl+C，再运行 `make dev-client` 即可加载改动。需要同时联调认证、管理端和后台任务时，改用 `make dev`，它构建 5 个模块并启动全部 10 个应用进程。两种模式都使用本地回环地址直连 RPC，日志和凭据位于 `work/native/`。

| 同一台电脑上的入口 | 地址 |
| --- | --- |
| App API | `http://127.0.0.1:18080` |
| 管理 API（`make dev`） | `http://127.0.0.1:18081` |
| WebSocket | `ws://127.0.0.1:18082/v1/ws` |
| app-api 就绪检查 | `http://127.0.0.1:18208/readyz` |

另开终端，在本仓库执行 `make -s token` 可取得临时用户令牌。HTTP 使用 `Authorization: Bearer <token>`，WebSocket 首帧发送 `{"type":"authenticate","token":"<token>"}`。账号注册、登录与会话刷新使用下方的 MySQL 联调流程。其余尚未实现的领域方法返回 501 和 `NOT_IMPLEMENTED`。

### 用户名注册和密码登录

在本目录执行 `make dev-account`，启动 MySQL 并应用账号迁移，再运行四个本地 Go 进程。只测用户名注册和密码登录时，使用本机自动生成的开发配置即可。客户端可以向以下接口发送请求。

| 接口 | 请求体 |
| --- | --- |
| `POST http://127.0.0.1:18080/v1/account/password/register` | `{"username":"demo_user","password":"your-long-password"}` |
| `POST http://127.0.0.1:18080/v1/account/password/login` | 与注册相同 |

两种请求都要带上 `Content-Type: application/json` 和 `Idempotency-Key`。每次操作生成一个 UUID，同一次网络重试复用原请求体和原键。注册成功可直接使用返回的访问令牌和刷新令牌。用户名由 3 至 32 个英文字母、数字或下划线组成，忽略字母大小写。密码长度按 UTF-8 编码计算，为 8 至 72 字节。收到令牌后可调用受保护的 HTTP 接口、连接 WebSocket 或使用 `POST /v1/account/refresh` 刷新会话。

### 微信登录与自动注册

微信开放平台移动应用提供 `WECHAT_APP_ID`、`WECHAT_APP_SECRET`。在服务端运行 `bash deploy/setup-local-env.sh`，将这两个键值添加到本机 `deploy/.env`（已被 Git 忽略），或将它们设为终端环境变量。密钥仅供账号服务调用微信接口，客户端通过微信 SDK 获取移动应用授权码。

```sh
cd ~/Desktop/dating-backend/dating-platform
make dev-wechat
```

此命令在 Docker 中启动本地 MySQL、应用账号迁移，再从终端启动四个原生服务。App HTTP 地址为 `http://127.0.0.1:18080`。MySQL 用户名和密码取自已有的 Compose 配置。Ctrl+C 停止原生服务。需要释放数据库资源时执行 `docker compose --env-file deploy/.env -f deploy/compose.yaml stop mysql`。更新协议或 Go 代码后重新执行 `make dev-wechat` 即可。

业务登录发送 `POST /v1/account/login`，请求体内提供 `code`，请求头提供 `Idempotency-Key`。首次授权自动注册并返回平台用户ID、访问与刷新令牌。登录成功后使用访问令牌请求 HTTP 或进行 WebSocket 首帧认证。会话刷新使用 `POST /v1/account/refresh`。

需要测试 APISIX、数据库、Kafka 或完整 Docker 环境时，启动 Docker，再执行：

```sh
make workspace
bash deploy/local-stack.sh up
```

网关入口为 `http://127.0.0.1:9080` 和 `ws://127.0.0.1:9080/v1/ws`。`bash deploy/local-stack.sh stop` 停止容器并保留卷。迁移已有环境时，Compose 项目名沿用 dating-app-server，原部署凭据应放在被 Git 忽略的 `deploy/.env`。更多分组命令见 [部署手册](deploy/README.md)。

## 开发与测试

```sh
make workspace
cd ../dating-account
make test build GO=../dating-platform/scripts/go
```

账号、资料和发现的实现分别位于 dating-account 的 `internal/account/`、`internal/profile/` 和 `internal/discovery/`。互动模块同样按领域组织。跨模块修改可在父目录的 `go.work` 中一起联调，版本化依赖记录在各仓库的 `go.mod`。

| 在 dating-platform 执行 | 作用 |
| --- | --- |
| `make test`、`make check` | 遍历各模块运行 Go 测试或 vet |
| `make verify` | 临时启动全部应用进程，验证路由、鉴权和指标，测试结束后关闭。Node.js 22+ 可同时运行 WS 聊天和游戏检查 |
| `make smoke-client`、`make smoke` | 分别检查运行中的 4 进程客户端环境和 10 进程完整应用环境 |
| `make verify-tls` | 使用 OpenSSL 测试 admin-api 到 verification-rpc 的双向 TLS 和身份校验 |
| `make generate` | 在 dating-shared 根据协议与路由生成 Go 代码和 HTTP 文档，要求 protoc 33.0，可通过 PROTOC 指定路径 |

协议源文件在 dating-shared 的 `proto/`、`api/routes.json`，客户端对接文档在同仓的 `api/CONTRACT.md`、`api/openapi.json`。

## 独立发布

dating-shared 按 Git 标签发布，各仓库在 `go.mod` 固定依赖版本。账号密码及微信登录接口使用 `v0.3.0`。当前工作区可直接使用各本地仓库。首次发布到团队远端时，先发布共享仓库及其标签，再发布依赖它的仓库。module 路径使用 `github.com/99xiangqin/`。使用私有仓库时给开发机配置 Git 读取权限和 `GOPRIVATE`，GitHub Actions 可使用只读的 `SHARED_READ_TOKEN` 仓库密钥。

每个应用仓库有 Dockerfile。构建发布镜像时将与 go.mod 版本一致的 dating-shared 检出目录作为 BuildKit 的 shared 上下文。生产环境为每次构建使用唯一镜像标签。在平台 Helm values 中设置 `images.account` 可更新账号服务，设置 `workloads.ws-gateway.image` 则可单独更新 WebSocket 进程。Helm 示例使用同一个 release 管理这些工作负载，执行整套 release 的 rollback 会恢复整套配置。详见 [部署手册](deploy/README.md)、[架构说明](docs/architecture.md) 和 [事件机制](docs/events.md)。
