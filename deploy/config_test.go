package deploy

import (
	"path/filepath"
	"testing"

	"github.com/99xiangqin/dating-shared/config"
)

// Validate local deployment files with the same parser and security constraints
// the real process uses, so YAML drift is caught before a container is launched.
func TestLocalProcessConfigurations(t *testing.T) {
	t.Setenv("APP_JWT_SECRET", "local-config-validation-app-secret-32-bytes")
	t.Setenv("ADMIN_JWT_SECRET", "local-config-validation-admin-secret-32-bytes")
	t.Setenv("RPC_SHARED_SECRET", "local-config-validation-rpc-secret-32-bytes")
	for _, key := range []string{"LOCAL_MYSQL_ENABLED", "LOCAL_REDIS_ENABLED", "LOCAL_OUTBOX_ENABLED"} {
		t.Setenv(key, "false")
	}
	files, err := filepath.Glob("local/configs/*.yaml")
	if err != nil {
		t.Fatal(err)
	}
	if len(files) != 10 {
		t.Fatalf("want 10 process configurations, got %d", len(files))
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
			if c.Role == "worker" && c.Worker.Enabled {
				t.Fatal("business workers must remain inactive in the scaffold")
			}
		})
	}
}
