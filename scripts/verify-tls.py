"""Exercise a real admin HTTP -> mTLS moderation Review on verification-rpc on loopback."""
from contextlib import contextmanager
import json
import os
from pathlib import Path
import secrets
import subprocess
import tempfile
import time

import local


@contextmanager
def service(name, directory, env, identity=None):
    config = local.config_for(name)
    certs = directory / "certs" / (identity or name)
    config.update(Mode="pro", Security={"TLS": {
        "Enabled": True, "CAFile": str(certs / "ca.crt"),
        "KeyFile": str(certs / "tls.key"), "CertFile": str(certs / "tls.crt"),
    }})
    path = directory / (name + ".json")
    path.write_text(json.dumps(config))
    with (directory / (name + ".log")).open("wb") as out:
        child = subprocess.Popen([local.binary_for(name), "-f", path], env=env, stdout=out, stderr=out)
        try:
            deadline = time.monotonic() + 15
            while True:
                if child.poll() is not None:
                    raise RuntimeError(f"{name} exited, check that native test ports are free")
                try:
                    status, body = local.request(local.READY[name], "/readyz", timeout=0.5)
                    if status == 200 and json.loads(body).get("service") == name:
                        break
                except OSError:
                    pass
                if time.monotonic() > deadline:
                    raise RuntimeError(f"{name} failed mTLS readiness")
                time.sleep(0.2)
            yield
        finally:
            child.terminate()
            try:
                child.wait(timeout=9)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()


def review(env):
    return local.request(local.HTTP["admin-api"], "/v1/admin/moderation/review", b"{}", {
        "Content-Type": "application/json", "Authorization": "Bearer " + local.token(env, admin=True),
        "Idempotency-Key": "mtls-review",
    })


if __name__ == "__main__":
    env = local.environment()
    with tempfile.TemporaryDirectory(prefix="verify-tls-", dir=local.WORK) as tmp:
        directory = Path(tmp)
        subprocess.run(["bash", local.ROOT / "deploy/setup-local-certs.sh"],
                       env=dict(os.environ, LOCAL_CERT_DIR=str(directory / "certs")), check=True)
        with service("verification-rpc", directory, env):
            with service("admin-api", directory, env):
                status, body = review(env)
                if status != 501 or json.loads(body)["error"]["code"] != "NOT_IMPLEMENTED":
                    raise RuntimeError(f"authenticated admin call expected 501, got {status}")
            with service("admin-api", directory, env, identity="app-api"):
                status, _ = review(env)
                if status != 403:
                    raise RuntimeError(f"wrong certificate identity expected 403, got {status}")
            with service("admin-api", directory, dict(env, RPC_SHARED_SECRET=secrets.token_hex(32))):
                status, _ = review(env)
                if status != 401:
                    raise RuntimeError(f"wrong service credential expected 401, got {status}")
    print("Production-mode admin -> verification-rpc moderation Review passed mTLS and service credential checks.")
