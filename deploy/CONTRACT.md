# Runtime deployment contract

Every module image runs `/app/server -f /app/config.yaml`.

Processes use HTTP 8080, RPC 8081, management HTTP 9091 (`/healthz`, `/readyz`) and Prometheus 9393 (`/metrics`). Ports are internal container ports. Each process gets its own YAML configuration. The account, interaction and verification processes have dedicated images. The three gateway processes share the gateway image, and the four workers share the workers image. Workload-specific image references in Helm permit releasing any one process independently.

Roles are `api`, `admin`, `websocket`, `rpc`, and `worker`. The account-rpc process serves account, profile and discovery. The interaction-rpc process serves interaction, inbox and game. The verification-rpc process serves verification and moderation. Worker kinds are outbox, notification, index, and analytics.

Production uses go-zero `Mode: pro`. Signing keys and database credentials are environment variables supplied through Kubernetes Secrets. `Auth.Required` is always true. The public account login exchanges a native WeChat authorization code and persists users and sessions in the core database. The account refresh endpoint rotates platform tokens. Other domain handlers currently return unimplemented. Worker enabled flags remain false until handlers exist.

The interaction process reads MYSQL_DSN for the interaction database, INBOX_MYSQL_DSN for the existing inbox database and GAME_MYSQL_DSN for the game database. Dependencies use MySQL DSN, Redis address and password, and Kafka brokers/TLS/SASL fields. Local scaffold containers have dependency checks disabled by default. Production dependency configuration is selected per workload.
