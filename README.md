# Patroni + etcd tutorial cluster

A small sandbox for learning etcd and Patroni. Three etcd nodes form a Raft-consensus
cluster, and two Patroni nodes use it as the DCS (distributed configuration store)
to manage a PostgreSQL cluster.

TLS is **optional**. The default `docker-compose.yml` runs everything over plain HTTP,
so you can focus on the basics. `docker-compose.tls.yml` flips every link to HTTPS
using a self-signed CA and one shared cert. The two files share the same images.

**Sandbox only.** When run plain: no auth, weak passwords, no host port mappings.
When run with TLS: self-signed CA, weak passwords, no host port mappings, no etcd
users, no Patroni REST auth. Do not run this configuration in production.

## Layout

- `Dockerfile` — single Debian image containing etcd, PostgreSQL 18, Patroni,
  and supervisor. Each container picks its role via the entrypoint set in
  compose.
- `docker-entrypoint-etcd.sh` / `docker-entrypoint-patroni.sh` — entrypoint
  scripts that stage TLS material from a bind-mount into the in-container
  location when present (and otherwise no-op), then install the matching
  supervisord config and exec supervisord.
- `patroni.yml` — plain Patroni config, baked into the image
- `patroni.tls.yml` — TLS Patroni config, bind-mounted over the plain one by the
  TLS compose file
- `supervisord-etcd.conf` — runs `etcd` inside each etcd container
- `supervisord-patroni.conf` — runs `patroni /etc/patroni/patroni.yml` (as the `postgres` user) inside each patroni container
- `docker-compose.yml` — plain mode (default)
- `docker-compose.tls.yml` — TLS mode, standalone (not an override)
- `tls/`, `generate-certs.sh` — generated CA and shared cert (only used by TLS mode)

Per-node identity (the `name` field and the `*_connect_address` values) is set
through `PATRONI_*` env vars in compose; the YAML is identical on both nodes.

## Bring it up — plain mode (default)

```sh
docker compose build
docker compose up -d
docker compose ps
```

The first patroni node to start will initialize the PostgreSQL cluster and become
the leader; the second will join as a replica. This takes ~10–20 seconds.

### Inspecting (plain)

Watch a single container's logs:

```sh
docker compose logs -f patroni1
```

Inspect the etcd cluster:

```sh
docker exec -it etcd1 etcdctl member list -w table
docker exec -it etcd1 etcdctl endpoint status -w table
```

Inspect the Patroni cluster:

```sh
docker exec -it patroni1 patronictl -c /etc/patroni/patroni.yml list
```

Connect to PostgreSQL. Use the unix socket as the `postgres` OS user so peer
authentication works without a password:

```sh
docker exec -it -u postgres patroni1 psql
docker exec -it -u postgres patroni2 psql   # the replica
```

In psql, check which node you're on:

```sql
SELECT pg_is_in_recovery();   -- false on leader, true on replica
```

From the leader, look at the replication slots:

```sql
SELECT application_name, client_addr, state, sync_state, write_lsn
  FROM pg_stat_replication;
```

## Bring it up — TLS mode

Same image, separate compose file. The TLS file bind-mounts `./tls/` onto
`/mnt/tls-host:ro`; the entrypoint scripts see it and stage the certs into
`/etc/etcd/tls/` and `/etc/patroni/tls/` with the perms each service needs
(key files become mode 0600 owned by `postgres` because that's what
PostgreSQL demands). It also bind-mounts `./patroni.tls.yml` over the
in-image plain patroni config.

```sh
./generate-certs.sh                              # only if tls/ doesn't exist yet
docker compose build                             # builds the shared images
docker compose -f docker-compose.tls.yml up -d
docker compose -f docker-compose.tls.yml ps
```

When you're done with TLS mode and want to go back to plain:

```sh
docker compose -f docker-compose.tls.yml down -v
docker compose up -d
```

The two compose files use the same container names and named volumes, so
you can't run both at once — `down` one before `up` of the other.

### TLS layout

One self-signed CA + one shared cert, used both as a server cert (etcd peer +
client, Patroni REST, PostgreSQL) and as a client cert (Patroni → etcd).
`extendedKeyUsage=serverAuth,clientAuth`. SANs: `etcd1`, `etcd2`, `etcd3`,
`localhost`, `127.0.0.1`.

| Surface | TLS mode |
|---|---|
| etcd peer (2380) | https with `--peer-client-cert-auth=true` |
| etcd client (2379) | https with `--client-cert-auth=true` |
| Patroni REST (8008) | https |
| PostgreSQL (5432) | `ssl=on`; pg_hba has only `hostssl` rules, so plain TCP is rejected |

### Inspecting (TLS)

etcdctl now needs the CA + client cert:

```sh
docker exec -it etcd1 etcdctl \
  --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/etcd/tls/ca.crt \
  --cert=/etc/etcd/tls/server.crt \
  --key=/etc/etcd/tls/server.key \
  member list -w table
```

Patroni REST now serves HTTPS on the same port:

```sh
docker exec -it patroni1 curl --cacert /etc/patroni/tls/ca.crt \
  https://localhost:8008/cluster | jq
```

psql over TLS (TCP only — the unix socket doesn't use it):

```sh
docker exec -it -u postgres patroni1 bash -c '
  PGSSLROOTCERT=/etc/patroni/tls/ca.crt \
  psql "host=127.0.0.1 port=5432 user=postgres password=postgres \
        dbname=postgres sslmode=verify-full" \
  -c "SELECT pid, ssl, version, cipher FROM pg_stat_ssl WHERE pid = pg_backend_pid();"'
```

Should report `ssl=t version=TLSv1.3`. Plain `psql "host=... sslmode=disable"`
is rejected by the `hostssl` rule.

### Regenerating the certs

```sh
./generate-certs.sh    # rewrites tls/{ca.crt,ca.key,server.crt,server.key}
```

Compose bind-mounts `./tls/` directly, so no rebuild is needed after regenerating
the certs — just restart the affected containers:

```sh
docker compose -f docker-compose.tls.yml restart
```

CA is good for 10 years, leaf cert for 1 year.

## Wipe and restart

```sh
docker compose down -v                # plain
docker compose -f docker-compose.tls.yml down -v   # tls
docker compose up -d
```
