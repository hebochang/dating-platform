{{- define "dating.labels" -}}
app.kubernetes.io/part-of: dating-platform
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "dating.config" -}}
Name: {{ .name }}
Mode: {{ .root.Values.mode }}
Role: {{ .workload.role }}
Domain: {{ default "" .workload.domain | quote }}
HTTP:
  Host: 0.0.0.0
  Port: 8080
  TimeoutMS: {{ ternary 9000 3000 (eq .workload.role "api") }}
RPC:
  ListenOn: 0.0.0.0:8081
{{- if eq .name "account-rpc" }}
  MethodTimeouts:
    - {FullMethod: /dating.account.v1.AccountService/Login, Timeout: 7s}
{{- else if eq .name "interaction-rpc" }}
  MethodTimeouts:
    - {FullMethod: /dating.interaction.v1.InteractionService/SendMessage, Timeout: 9s}
{{- end }}
Management:
  Host: 0.0.0.0
  Port: 9091
Log:
  ServiceName: {{ .name }}
  Mode: console
  Level: info
Prometheus:
  Host: 0.0.0.0
  Port: 9393
  Path: /metrics
{{- if .root.Values.telemetry.enabled }}
Telemetry:
  Name: {{ .name }}
  Endpoint: {{ .root.Values.telemetry.endpoint | quote }}
  Batcher: otlpgrpc
  Sampler: {{ .root.Values.telemetry.sampler }}
{{- end }}
Auth:
  Issuer: {{ .root.Values.auth.issuer | quote }}
  Audience: {{ ternary .root.Values.auth.adminAudience .root.Values.auth.audience (eq .workload.role "admin") | quote }}
  SecretEnv: {{ ternary "ADMIN_JWT_SECRET" "APP_JWT_SECRET" (eq .workload.role "admin") }}
  Required: true
Security:
  ServiceTokenEnv: RPC_SHARED_SECRET
  TLS:
    Enabled: {{ .root.Values.tls.enabled }}
    CAFile: /var/run/dating-tls/ca.crt
    CertFile: /var/run/dating-tls/tls.crt
    KeyFile: /var/run/dating-tls/tls.key
Dependencies:
  MySQL:
    Enabled: {{ dig "mysqlEnabled" .root.Values.dependencies.mysql.enabled .workload }}
    DSNEnv: {{ .root.Values.dependencies.mysql.dsnEnv }}
{{- with .workload.additionalDSNEnvs }}
    AdditionalDSNEnvs: {{ . | toJson }}
{{- end }}
    MaxOpen: {{ .root.Values.dependencies.mysql.maxOpen }}
    MaxIdle: {{ .root.Values.dependencies.mysql.maxIdle }}
  Redis:
    Enabled: {{ .root.Values.dependencies.redis.enabled }}
    Address: {{ .root.Values.dependencies.redis.address | quote }}
    PasswordEnv: {{ .root.Values.dependencies.redis.passwordEnv }}
    TLS: {{ .root.Values.dependencies.redis.tls }}
  Kafka:
    Enabled: {{ .root.Values.dependencies.kafka.enabled }}
    Brokers: {{ .root.Values.dependencies.kafka.brokers | toJson }}
    Topic: {{ default .root.Values.dependencies.kafka.topic .workload.kafkaTopic | quote }}
    UsernameEnv: {{ .root.Values.dependencies.kafka.usernameEnv }}
    PasswordEnv: {{ .root.Values.dependencies.kafka.passwordEnv }}
    TLS: {{ .root.Values.dependencies.kafka.tls }}
Worker:
  Kind: {{ default "" .workload.workerKind | quote }}
  Enabled: {{ default false .workload.workerEnabled }}
WebSocket:
  AllowedOrigins: {{ .root.Values.websocket.allowedOrigins | toJson }}
  MaxConnections: {{ .root.Values.websocket.maxConnections }}
  MaxMessageBytes: {{ .root.Values.websocket.maxMessageBytes }}
  HeartbeatSeconds: {{ .root.Values.websocket.heartbeatSeconds }}
  AuthTimeoutSeconds: {{ .root.Values.websocket.authTimeoutSeconds }}
{{- if or (eq .workload.role "api") (eq .workload.role "admin") (eq .workload.role "websocket") }}
Backends:
{{- $domains := default (keys .root.Values.rpcServices | sortAlpha) .root.Values.rpcDomains }}
{{- range (default $domains .workload.backends) }}
{{- $service := required (printf "missing rpcServices mapping for domain %s" .) (index $.root.Values.rpcServices .) }}
  {{ . }}:
{{- if $.root.Values.discovery.kubernetes }}
    Target: {{ printf "k8s://%s/%s:8081" $.root.Release.Namespace $service | quote }}
{{- else }}
    Endpoints: [{{ printf "%s:8081" $service | quote }}]
{{- end }}
    NonBlock: true
    Timeout: {{ ternary $.root.Values.discovery.accountTimeoutMs $.root.Values.discovery.timeoutMs (eq . "account") }}
{{- end }}
{{- end }}
{{- end -}}
