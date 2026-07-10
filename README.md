# Patroni + etcd tutorial cluster

A small sandbox for learning etcd and Patroni. One image, four ways to run
it: a one-container cluster with bare `docker run`, or one of three docker
compose files for single-node, multi-node plain, or multi-node TLS.

**Sandbox only.** Weak passwords, no etcd users, no Patroni REST auth.
Do not run this configuration in production.

## Variants

| | Single node | Multi-node |
|---|---|---|
| **Plain** | [`docker run`](#variant-1-single-node-with-docker-run) **or** [`docker compose -f docker-compose.solo.yml`](#variant-2-single-node-with-docker-compose) | [`docker compose`](#variant-3-multi-node-plain-with-docker-compose) |
| **TLS**   | _not provided_ | [`docker compose -f docker-compose.tls.yml`](#variant-4-multi-node-tls-with-docker-compose) |

All four use the same `patroni-lab:latest` image. The compose files only differ
in which `patroni.yml` they bind-mount and which ports / env vars they set.

You need **Docker** with the compose plugin. To run multi-node or the TLS
variant you also need at least 2 GB of free RAM.

Build the image once (used by every variant):

```sh
docker build -t patroni-lab:latest .
```

---

## Variant 1: single-node with `docker run`

The simplest possible setup: one container running one etcd member and one
Patroni-managed PostgreSQL. No env vars, no bind-mounted config — the
baked-in `/etc/patroni/patroni.yml` (solo config) and the `ENV` defaults in
the Dockerfile do all the work.

```sh
docker run -d --name patroni-lab \
  -p 5432:5432 -p 8008:8008 -p 2379:2379 \
  -v patroni-lab_pg:/var/lib/postgresql/18 \
  -v patroni-lab_etcd:/var/lib/etcd \
  patroni-lab:latest
```

Wait ~15s for PostgreSQL to initialize, then:

```sh
PGPASSWORD=postgres psql -h 127.0.0.1 -U postgres -c "SELECT pg_is_in_recovery();"
curl -s http://127.0.0.1:8008/cluster | jq
docker exec patroni-lab etcdctl endpoint health
```

Sandbox credentials (see `patroni.yml`): `postgres` / `postgres` for the
superuser and replication, `postgres` / `postgres` for pg_hba `peer` over
`local`.

Tear down:

```sh
docker stop patroni-lab && docker rm patroni-lab
docker volume rm patroni-lab_pg patroni-lab_etcd
```

---

## Variant 2: single-node with `docker compose`

Same thing as variant 1, but driven by compose so you can use `docker
compose logs -f`, `docker compose down`, etc.

```sh
docker compose -f docker-compose.solo.yml up -d
docker compose -f docker-compose.solo.yml ps
docker compose -f docker-compose.solo.yml logs -f
```

Wipe:

```sh
docker compose -f docker-compose.solo.yml down -v
```

---

## Variant 3: multi-node plain with `docker compose`

Three etcd members (`etcd1`, `etcd2`, `etcd3`) and two Patroni nodes
(`patroni1`, `patroni2`) on a private bridge network. `patroni.multi.yml`
is bind-mounted over the baked-in solo config so each Patroni node has the
3-endpoint etcd hosts list.

```sh
docker compose up -d
docker compose ps
```

~10–20s after the etcd healthcheck passes, `patroni1` initializes the
PostgreSQL cluster and becomes the leader; `patroni2` joins as a streaming
replica.

```sh
docker exec etcd1 etcdctl member list -w table
docker exec patroni1 patronictl -c /etc/patroni/patroni.yml list
docker exec -it -u postgres patroni1 psql    # the leader
docker exec -it -u postgres patroni2 psql    # the replica
```

Wipe:

```sh
docker compose down -v
```

---

## Variant 4: multi-node TLS with `docker compose`

Same shape as variant 3, but every connection is encrypted: etcd peer + client
HTTPS, Patroni REST HTTPS, PostgreSQL with `ssl=on` and only `hostssl` rules
in `pg_hba.conf` (so plain TCP is rejected).

The TLS compose file bind-mounts `./tls/` onto `/mnt/tls-host:ro`; the
entrypoint scripts stage the certs into `/etc/etcd/tls/` and
`/etc/patroni/tls/` with the perms each service needs (etcd: mode 0644
owned by root; Patroni: keys mode 0600 owned by `postgres` because that's
what PostgreSQL demands). It also bind-mounts `./patroni.tls.yml` over the
in-image solo patroni config.

```sh
./generate-certs.sh                          # only if tls/ doesn't exist yet
docker compose -f docker-compose.tls.yml up -d
docker compose -f docker-compose.tls.yml ps
```

Sanity-check that everything is actually encrypted:

```sh
docker exec -it etcd1 etcdctl \
  --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/etcd/tls/ca.crt \
  --cert=/etc/etcd/tls/server.crt \
  --key=/etc/etcd/tls/server.key \
  member list -w table

docker exec -it patroni1 curl --cacert /etc/patroni/tls/ca.crt \
  https://localhost:8008/cluster | jq

docker exec -it -u postgres patroni1 bash -c '
  PGSSLROOTCERT=/etc/patroni/tls/ca.crt \
  psql "host=127.0.0.1 port=5432 user=postgres password=postgres \
        dbname=postgres sslmode=verify-full" \
  -c "SELECT pid, ssl, version FROM pg_stat_ssl WHERE pid = pg_backend_pid();"'
```

The plain and TLS compose files use the same container names and named
volumes, so `down -v` one before `up` of the other:

```sh
docker compose down -v                                  # tear down plain
docker compose -f docker-compose.tls.yml up -d          # bring up TLS
```

Regenerate certs without rebuilding the image:

```sh
./generate-certs.sh
docker compose -f docker-compose.tls.yml restart
```

CA is good for 10 years, leaf cert for 1 year.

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

---

## Working with the cluster

A few commands that are useful across all variants:

```sh
# Inspect the cluster state.
docker exec patroni1 patronictl -c /etc/patroni/patroni.yml list      # multi-node
docker exec patroni-lab patronictl -c /etc/patroni/patroni.yml list    # solo

# Write a row, then read it back from a replica to see replication working.
docker exec -it -u postgres <container> psql -c "CREATE DATABASE demo;"
docker exec -it -u postgres <container> psql -d demo -c \
  "CREATE TABLE t (id int PRIMARY KEY, note text);
   INSERT INTO t VALUES (1, 'hello from the leader');"

# Stop the leader and watch a replica get promoted (multi-node only).
docker exec patroni1 patronictl -c /etc/patroni/patroni.yml pause
docker exec patroni2 patronictl -c /etc/patroni/patroni.yml list     # patroni2 is now Leader
docker exec patroni1 patronictl -c /etc/patroni/patroni.yml resume
```

Replace `<container>` with `patroni-lab` (variant 1) or `patroni` (variant 2)
or `patroni1` (variants 3 and 4).

---

## File layout

- `Dockerfile` — single Debian image containing etcd, PostgreSQL 18, Patroni,
  and supervisor. The baked-in `patroni.yml` is the solo config; the default
  entrypoint (`docker-entrypoint-all.sh`) runs both etcd and Patroni together.
- `docker-entrypoint-etcd.sh` — entrypoint for the etcd-only containers in
  the multi-node setups. Stages TLS if mounted, installs
  `supervisord-etcd.conf`, execs supervisord.
- `docker-entrypoint-patroni.sh` — same idea for the Patroni containers.
- `docker-entrypoint-all.sh` — default entrypoint. Runs etcd + Patroni under
  one supervisord.
- `patroni.yml` — solo Patroni config (1 etcd endpoint at `127.0.0.1:2379`,
  `name: patroni1`, `connect_address` hardcoded). Baked into the image.
- `patroni.multi.yml` — multi-node plain Patroni config. Bind-mounted by
  `docker-compose.yml`.
- `patroni.tls.yml` — multi-node TLS Patroni config. Bind-mounted by
  `docker-compose.tls.yml`.
- `supervisord-etcd.conf`, `supervisord-patroni.conf`, `supervisord-all.conf`
  — picked by the respective entrypoints.
- `docker-compose.yml` — multi-node plain.
- `docker-compose.tls.yml` — multi-node TLS.
- `docker-compose.solo.yml` — single-container plain (equivalent to variant 1).
- `tls/`, `generate-certs.sh` — generated CA and shared cert (used by TLS).
