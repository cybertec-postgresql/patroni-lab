# Patroni + etcd tutorial cluster

A small sandbox for learning etcd and Patroni. Three etcd nodes form a Raft-consensus
cluster over TLS, and two Patroni nodes use it as the DCS (distributed configuration
store) to manage a PostgreSQL cluster — also over TLS, end to end.

**Sandbox only.** Self-signed CA, simple passwords, no host port mappings, no
etcd users, no Patroni REST auth. Do not run this configuration in production.

## Layout

- `etcd.Dockerfile` — Debian + etcd-server + etcd-client + supervisor
- `patroni.Dockerfile` — Debian + PGDG PostgreSQL 18 + Patroni + supervisor
- `patroni.yml` — single shared Patroni config used by both patroni nodes
- `supervisord-etcd.conf` — runs `etcd` inside each etcd container
- `supervisord-patroni.conf` — runs `patroni /etc/patroni/patroni.yml` (as the `postgres` user) inside each patroni container
- `docker-compose.yml` — five services on a single `cluster` bridge network
- `tls/` — the generated CA and shared server/client cert (see "TLS" below)
- `generate-certs.sh` — re-creates the contents of `tls/`

Per-node identity (the `name` field and the `*_connect_address` values) is set
through `PATRONI_*` env vars in compose; the YAML is identical on both nodes.

## TLS

Everything talks TLS, with **one** self-signed CA and **one** shared cert
that is used both as a server cert (etcd peer + client, Patroni REST,
PostgreSQL) and as a client cert (Patroni → etcd). The cert has
`extendedKeyUsage=serverAuth,clientAuth` and SANs covering
`etcd1`, `etcd2`, `etcd3`, `localhost`, `127.0.0.1`.

| Surface | Server side | Client side |
|---|---|---|
| etcd peer (2380) | `ssl=on`, cert signed by CA, `--peer-client-cert-auth=true` | every etcd node presents the same cert |
| etcd client (2379) | `ssl=on`, cert signed by CA, `--client-cert-auth=true` | Patroni presents the same cert (via `etcd3.cert`) |
| Patroni REST (8008) | `ssl=on` via `restapi.certfile/keyfile` | anything inside the cluster talks HTTPS; the docker healthcheck uses `curl --cacert` |
| PostgreSQL (5432) | `ssl=on`, cert signed by CA | connections inside the cluster negotiate TLS (libpq `sslmode=prefer`) |

`pg_hba` only has `hostssl` rules, so plain TCP connections to PostgreSQL
are rejected — TLS is mandatory over the network.

### Regenerating the certs

```sh
./generate-certs.sh     # rewrites tls/{ca.crt,ca.key,server.crt,server.key}
docker compose build    # certs are COPYed into both images
docker compose up -d    # in-place rollout is fine; volumes are preserved
```

The CA is good for 10 years, the leaf cert for 1 year. Both files are
mode 0644 on disk because both Dockerfiles reset ownership/mode at
build time (etcd image: 0644 root; patroni image: 0644 for `*.crt`,
0600 for `*.key` owned by `postgres`, because PostgreSQL refuses to
start if the key has any group/other access bits).

**Heads-up:** the CA private key (`tls/ca.key`) is committed to git for
the convenience of `git clone && docker compose up`. Treat the repo as
private and the certs as not-secret.

## Bring it up

```sh
docker compose build
docker compose up -d
docker compose ps
```

The first patroni node to start will initialize the PostgreSQL cluster and become
the leader; the second will join as a replica. This takes ~10–20 seconds.

## Inspecting

Watch a single container's logs:

```sh
docker compose logs -f patroni1
```

Inspect the etcd cluster. The CA flag and `--cert/--key` are needed because
the etcdctl client now speaks TLS:

```sh
docker exec -it etcd1 etcdctl \
  --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/etcd/tls/ca.crt \
  --cert=/etc/etcd/tls/server.crt \
  --key=/etc/etcd/tls/server.key \
  member list -w table
```

Inspect the Patroni cluster:

```sh
docker exec -it patroni1 patronictl -c /etc/patroni/patroni.yml list
```

Connect to PostgreSQL. Use the unix socket as the `postgres` OS user so peer
authentication works without a password (TLS is only meaningful over TCP, and
the unix-socket connection doesn't use it):

```sh
docker exec -it -u postgres patroni1 psql
docker exec -it -u postgres patroni2 psql   # the replica
```

In psql, check which node you're on:

```sql
SELECT pg_is_in_recovery();   -- false on leader, true on replica
```

To exercise TLS from a client (over TCP, against the leader):

```sh
docker exec -it -u postgres patroni1 bash -c '
  PGSSLROOTCERT=/etc/patroni/tls/ca.crt \
  psql "host=127.0.0.1 port=5432 user=postgres password=postgres \
        dbname=postgres sslmode=verify-full" \
  -c "SELECT pid, ssl, version, cipher FROM pg_stat_ssl WHERE pid = pg_backend_pid();"'
```

That should report `ssl=t`, `version=TLSv1.3`. `sslmode=require` also works
if you don't want to verify the hostname. Plain `psql "host=... sslmode=disable"`
is rejected by the `hostssl` rule.

Patroni REST API now serves HTTPS on the same port (8008). Use `--cacert`:

```sh
docker exec -it patroni1 curl --cacert /etc/patroni/tls/ca.crt \
  https://localhost:8008/cluster | jq
```

From the leader, look at the replication slots:

```sql
SELECT application_name, client_addr, state, sync_state, write_lsn
  FROM pg_stat_replication;
```

## Wipe and restart

```sh
docker compose down -v   # -v also removes the named volumes
docker compose up -d
```
