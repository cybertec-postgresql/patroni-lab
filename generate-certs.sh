#!/usr/bin/env bash
# Generate a self-signed CA and one shared server+client cert for the
# training cluster. The single cert is used both as the etcd server cert
# (on all three etcd nodes) AND as the patroni client cert when talking
# to etcd. It also doubles as the Patroni REST API server cert and as
# the PostgreSQL server cert.
#
# The cert has extendedKeyUsage=serverAuth,clientAuth so the same file
# works in both roles. SANs cover every hostname clients reach over TLS:
#   DNS:etcd1, DNS:etcd2, DNS:etcd3, DNS:pgbackrest,
#   DNS:patroni1, DNS:patroni2, DNS:localhost, IP:127.0.0.1
#
# Re-run this any time you want fresh certs. The files are bind-mounted
# into the TLS containers at runtime, so just `docker compose -f
# docker-compose.tls.yml restart` to pick up new ones — no rebuild.
set -euo pipefail

cd "$(dirname "$0")"
OUT=tls
mkdir -p "$OUT"

# --- CA -----------------------------------------------------------------
openssl genrsa -out "$OUT/ca.key" 2048 2>/dev/null
openssl req -x509 -new -nodes -key "$OUT/ca.key" -sha256 -days 3650 \
  -subj "/CN=Training CA" \
  -out "$OUT/ca.crt"

# --- Shared server+client cert -----------------------------------------
openssl genrsa -out "$OUT/server.key" 2048 2>/dev/null
openssl req -new -key "$OUT/server.key" \
  -subj "/CN=patroni-lab" \
  -out "$OUT/server.csr"

cat > "$OUT/server.ext" <<'EOF'
subjectAltName = DNS:etcd1,DNS:etcd2,DNS:etcd3,DNS:pgbackrest,DNS:patroni1,DNS:patroni2,DNS:localhost,IP:127.0.0.1
extendedKeyUsage = serverAuth,clientAuth
EOF

openssl x509 -req -in "$OUT/server.csr" \
  -CA "$OUT/ca.crt" -CAkey "$OUT/ca.key" -CAcreateserial \
  -out "$OUT/server.crt" -days 365 -sha256 \
  -extfile "$OUT/server.ext"

rm -f "$OUT/server.csr" "$OUT/server.ext" "$OUT/ca.srl"

# World-readable so the bind-mount into the TLS compose containers
# works regardless of host umask; the entrypoint scripts then reset
# perms as needed for each service's runtime user.
chmod 0644 "$OUT"/*

ls -l "$OUT"
