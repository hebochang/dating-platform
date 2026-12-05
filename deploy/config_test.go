package deploy

import (
	"path/filepath"
	"testing"
	"time"

	"github.com/99xiangqin/dating-shared/config"
)

// 用真实进程相同的解析器和安全约束校验本地部署文件，
// 以便在容器启动前发现 YAML 偏差。
func TestLocalProcessConfigurations(t *testing.T) {
	t.Setenv("APP_JWT_SECRET", "local-config-validation-app-secret-32-bytes")
	t.Setenv("ADMIN_JWT_SECRET", "local-config-validation-admin-secret-32-bytes")
	t.Setenv("RPC_SHARED_SECRET", "local-config-validation-rpc-secret-32-bytes")
	for _, key := range []string{"LOCAL_MYSQL_ENABLED", "LOCAL_REDIS_ENABLED", "LOCAL_OUTBOX_ENABLED", "LOCAL_CHAT_ENABLED"} {
		t.Setenv(key, "false")
	}
	files, err := filepath.Glob("local/configs/*.yaml")
	if err != nil {
		t.Fatal(err)
	}
	if len(files) != 11 {
		t.Fatalf("want 11 process configurations, got %d", len(files))
	}
	for _, path := range files {
		t.Run(filepath.Base(path), func(t *testing.T) {
			c, err := config.Load(path)
			if err != nil {
				t.Fatal(err)
			}
			if c.Management.Port != 9091 || c.Prometheus.Port != 9393 {
				t.Fatal("management or metrics port differs from deployment probes")
			}
			if c.Role == "admin" && c.Auth.SecretEnv != "ADMIN_JWT_SECRET" {
				t.Fatal("administration must use its own signing key")
			}
			if c.Name == "account-rpc" {
				methods := c.RPC.MethodTimeouts
				if len(methods) != 1 || methods[0].FullMethod != "/dating.account.v1.AccountService/Login" || methods[0].Timeout != 7*time.Second {
					t.Fatal("account login must allow time for the provider exchange and database commit")
				}
			}
			if c.Name == "app-api" {
				if rpc := c.Backends["account"].Timeout; rpc <= 7000 || c.HTTP.TimeoutMS <= rpc {
					t.Fatal("account RPC client and HTTP deadlines must outlast the login handler")
				}
			}
			if c.Role == "worker" && c.Worker.Enabled {
				t.Fatal("business workers must remain inactive in the scaffold")
			}
		})
	}
}
