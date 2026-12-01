#!/usr/bin/env bash
set -euo pipefail

deployment_dir="$(cd "$(dirname "$0")" && pwd)"
cert_dir="${LOCAL_CERT_DIR:-$deployment_dir/.certs}"
umask 077
mkdir -p "$cert_dir"

if [[ ! -f "$cert_dir/ca.key" ]]; then
  openssl ecparam -name prime256v1 -genkey -noout -out "$cert_dir/ca.key"
  openssl req -new -x509 -sha256 -days 7 \
    -key "$cert_dir/ca.key" -out "$cert_dir/ca.crt" \
    -subj '/CN=dating-local-development-ca'
fi

for service in app-api admin-api ws-gateway account-rpc interaction-rpc verification-rpc outbox-relay notification-worker index-worker analytics-worker; do
  mkdir -p "$cert_dir/$service"
  if [[ -f "$cert_dir/$service/tls.crt" ]]; then
    continue
  fi
  openssl ecparam -name prime256v1 -genkey -noout -out "$cert_dir/$service/tls.key"
  openssl req -new -sha256 -key "$cert_dir/$service/tls.key" \
    -out "$cert_dir/$service/request.csr" -subj "/CN=$service"
  cat > "$cert_dir/$service/extensions.cnf" <<EOF
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyAgreement
extendedKeyUsage=serverAuth,clientAuth
subjectAltName=DNS:$service,DNS:$service.dating,DNS:$service.dating.svc,DNS:$service.dating.svc.cluster.local,DNS:localhost,IP:127.0.0.1
EOF
  openssl x509 -req -sha256 -days 7 -in "$cert_dir/$service/request.csr" \
    -CA "$cert_dir/ca.crt" -CAkey "$cert_dir/ca.key" -CAcreateserial \
    -extfile "$cert_dir/$service/extensions.cnf" -out "$cert_dir/$service/tls.crt" 2>/dev/null
  cp "$cert_dir/ca.crt" "$cert_dir/$service/ca.crt"
done
printf 'Created local seven-day mTLS material in %s\n' "$cert_dir"
