"""Native development topology. Run from make dev, make smoke or make token."""
import argparse
import base64
import hashlib
import hmac
import json
import os
from pathlib import Path
import secrets
import shutil
import signal
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / "work/native"
RPC = {"account": 18100, "interaction": 18103, "verification": 18106}
RPC_GROUPS = {
    "account": ("account", "profile", "discovery"),
    "interaction": ("interaction", "inbox", "game"),
    "verification": ("verification", "moderation"),
}
DOMAIN_PORT = {domain: RPC[group] for group, domains in RPC_GROUPS.items() for domain in domains}
HTTP = {"app-api": 18080, "admin-api": 18081, "ws-gateway": 18082}
WORKERS = {"outbox-relay": "outbox", "notification-worker": "notification",
           "index-worker": "index", "analytics-worker": "analytics"}
NAMES = [group + "-rpc" for group in RPC] + list(HTTP) + list(WORKERS)
# Keep the native probe addresses stable across changes to the RPC topology.
READY = {group + "-rpc": port + 100 for group, port in RPC.items()}
READY.update({name: 18208 + i for i, name in enumerate([*HTTP, *WORKERS])})
METRICS = {name: port + 100 for name, port in READY.items()}
HOST = "127.0.0.1"


def binary_for(name):
    if name in HTTP:
        module = "gateway"
    elif name in WORKERS:
        module = "workers"
    else:
        module = name.removesuffix("-rpc")
    return ROOT / "bin" / ("dating-" + module)


def environment():
    WORK.mkdir(parents=True, exist_ok=True)
    path = WORK / "credentials.json"
    if not path.exists():
        values = {k: secrets.token_hex(32) for k in ("RPC_SHARED_SECRET", "APP_JWT_SECRET", "ADMIN_JWT_SECRET")}
        tmp = WORK / ("credentials." + secrets.token_hex(8))
        with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as out:
            json.dump(values, out)
        try:
            os.link(tmp, path)
        except FileExistsError:
            pass
        finally:
            tmp.unlink()
    return dict(os.environ, **json.loads(path.read_text()))


def config_for(name):
    c = {"Name": name, "Mode": "dev", "Log": {"Mode": "console", "Level": "info"},
         "Management": {"Host": HOST, "Port": READY[name]},
         "Prometheus": {"Host": HOST, "Port": METRICS[name], "Path": "/metrics"}}
    if name in HTTP:
        c["Role"] = {"app-api": "api", "admin-api": "admin", "ws-gateway": "websocket"}[name]
        c["HTTP"] = {"Host": HOST, "Port": HTTP[name]}
        domains = DOMAIN_PORT
        if name == "admin-api":
            c["Auth"] = {"Audience": "dating-admin", "SecretEnv": "ADMIN_JWT_SECRET"}
            domains = ["moderation"]
        elif name == "ws-gateway":
            domains = ["interaction", "game"]
        c["Backends"] = {d: {"Endpoints": [f"{HOST}:{DOMAIN_PORT[d]}"]} for d in domains}
    elif name in WORKERS:
        c.update(Role="worker", Worker={"Kind": WORKERS[name], "Enabled": False})
    else:
        domain = name[:-4]
        c.update(Role="rpc", Domain=domain, RPC={"ListenOn": f"{HOST}:{RPC[domain]}"})
    return c


def token(env, admin=False):
    def encode(value):
        return base64.urlsafe_b64encode(value).decode().rstrip("=")
    audience, role, key = ("dating-admin", "admin", "ADMIN_JWT_SECRET") if admin else ("dating-app", "user", "APP_JWT_SECRET")
    header = encode(b'{"alg":"HS256","typ":"JWT"}')
    claims = {"sub": "local-demo", "iss": "99xiangqin", "aud": audience, "role": role, "exp": int(time.time()) + 900}
    body = header + "." + encode(json.dumps(claims).encode())
    return body + "." + encode(hmac.new(env[key].encode(), body.encode(), hashlib.sha256).digest())


def request(port, path, data=None, headers=None, timeout=3):
    req = urllib.request.Request(f"http://{HOST}:{port}{path}", data=data, headers=headers or {})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as res:
            return res.status, res.read()
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read()


def smoke(env):
    for name in NAMES:
        status, body = request(READY[name], "/readyz")
        if status != 200 or json.loads(body).get("service") != name:
            raise RuntimeError(f"{name} readiness: {status}")
    routes = json.loads((ROOT.parent / "dating-shared/api/routes.json").read_text())
    for route in routes:
        admin = route.get("admin", False)
        port = HTTP["admin-api" if admin else "app-api"]
        headers = {"Content-Type": "application/json", "Idempotency-Key": "smoke-" + secrets.token_hex(6)}
        if not route.get("public", False):
            status, _ = request(port, route["path"], b"{}", headers)
            if status != 401:
                raise RuntimeError(f"{route['path']} unauthenticated: {status}")
            headers["Authorization"] = "Bearer " + token(env, admin)
        status, body = request(port, route["path"], b"{}", headers)
        if status != 501 or json.loads(body)["error"]["code"] != "NOT_IMPLEMENTED":
            raise RuntimeError(f"{route['path']} expected 501, got {status}")
    status, body = request(METRICS["app-api"], "/metrics")
    if status != 200 or b"go_goroutines" not in body:
        raise RuntimeError("Prometheus endpoint unavailable")
    if shutil.which("node"):
        version = subprocess.check_output(["node", "-p", "typeof WebSocket"], text=True).strip()
        if version == "function":
            subprocess.run(["node", ROOT / "scripts/socket-smoke.mjs"],
                           env=dict(env, LOCAL_TEST_TOKEN=token(env)), check=True, timeout=15)
    print(f"{len(NAMES)} services ready; {len(routes)} RPC-backed routes, JWT checks and metrics passed.", flush=True)


def start(env, verify=False):
    # Check every binding before starting any subprocess.
    for table in (RPC, HTTP, READY, METRICS):
        for name, port in table.items():
            with socket.socket() as probe:
                probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                try:
                    probe.bind((HOST, port))
                except OSError as exc:
                    raise RuntimeError(f"{name}: {HOST}:{port} already in use") from exc
    processes = {}
    try:
        for name in NAMES:
            path = WORK / (name + ".json")
            path.write_text(json.dumps(config_for(name), indent=2))
            with (WORK / (name + ".log")).open("wb") as log:
                processes[name] = subprocess.Popen([binary_for(name), "-f", path], cwd=ROOT, env=env,
                                                    stdout=log, stderr=log, start_new_session=True)
        pending = set(NAMES)
        deadline = time.monotonic() + 60
        while pending:
            for name in list(pending):
                if processes[name].poll() is not None:
                    raise RuntimeError(f"{name} exited; see {WORK}/{name}.log")
                try:
                    code, body = request(READY[name], "/readyz", timeout=0.5)
                    if code == 200 and json.loads(body)["service"] == name:
                        pending.remove(name)
                except OSError:
                    pass
            if pending and time.monotonic() > deadline:
                raise RuntimeError("readiness timeout: " + ", ".join(sorted(pending)))
            time.sleep(0.15)
        print("Ready: app http://127.0.0.1:18080   admin :18081   websocket :18082   (Ctrl+C stops all)", flush=True)
        if verify:
            smoke(env)
            return
        while True:
            for name, process in processes.items():
                if process.poll() is not None:
                    raise RuntimeError(f"{name} exited; see {WORK}/{name}.log")
            time.sleep(0.5)
    finally:
        for process in processes.values():
            if process.poll() is None:
                process.terminate()
        deadline = time.monotonic() + 9
        for process in processes.values():
            try:
                process.wait(timeout=max(0.05, deadline - time.monotonic()))
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("dev", "smoke", "verify", "token", "admin-token"))
    mode = parser.parse_args().mode
    env = environment()
    try:
        if mode in ("dev", "verify"):
            def stop(_sig, _frame):
                raise KeyboardInterrupt()
            signal.signal(signal.SIGTERM, stop)
            start(env, verify=mode == "verify")
        elif mode == "smoke":
            smoke(env)
        else:
            print(token(env, admin=mode == "admin-token"))
    except KeyboardInterrupt:
        pass
    except (RuntimeError, OSError) as exc:
        sys.exit(str(exc))
