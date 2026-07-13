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

All four use the same `patroni-lab:latest` image. The compose files differ
in which `patroni/<variant>.yml` they bind-mount and which ports / env vars
they set; the TLS compose additionally bind-mounts `./tls/` (for certs) and
`./pgbackrest/repo.conf` (over the in-image client config) on the pgbackrest
container. The image ships `pgbackrest` and a baked-in client config in
every variant, but only the TLS variant runs the `pgbackrest` repo server
container that the client connects to (usage is optional, see
[Working with pgbackrest](#working-with-pgbackrest)).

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

These assume `psql` and `jq` are installed on the host. If they aren't,
use `docker exec -u postgres patroni-lab psql ...` and `docker exec
patroni-lab curl ...` instead (psql and curl ship inside the image).

Sandbox credentials (see `patroni/solo.yml`): `postgres` / `postgres` for the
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
(`patroni1`, `patroni2`) on a private bridge network. `patroni/multi.yml`
is bind-mounted over the baked-in solo config so each Patroni node has the
3-endpoint etcd hosts list.

```sh
docker compose up -d
docker compose ps
```

~10–20s after the etcd healthcheck passes, one of the patroni nodes
wins the DCS lock and initializes the cluster as leader; the other
joins as a streaming replica. Whichever wins is timing-dependent
(usually patroni1 because it tends to start a hair sooner, but don't
rely on it — check `patronictl list`).

```sh
docker exec etcd1 etcdctl member list -w table
docker exec patroni1 patronictl -c /etc/patroni/patroni.yml list
docker exec -u postgres <leader>   psql    # whichever node is leader
docker exec -u postgres <replica>  psql    # whichever node is replica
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
entrypoint scripts stage the certs into `/etc/etcd/tls/`,
`/etc/patroni/tls/`, and `/etc/pgbackrest/tls/` with the perms each
service needs: certs mode 0644, keys mode 0600 owned by `postgres`
(etcd runs as root and is fine with looser perms; PostgreSQL refuses
to start with more-open key files; pgbackrest refuses keys with
group/world bits set). It also bind-mounts `./patroni/tls.yml` over
the in-image solo patroni config, and `./pgbackrest/repo.conf` over
the in-image pgbackrest client config for the `pgbackrest` repo server
container.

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

docker exec patroni1 curl --cacert /etc/patroni/tls/ca.crt \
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
client, Patroni REST, PostgreSQL, pgbackrest repo server) and as a client
cert (Patroni → etcd, pgbackrest client → pgbackrest repo server).
`extendedKeyUsage=serverAuth,clientAuth`. SANs: `etcd1`, `etcd2`, `etcd3`,
`pgbackrest`, `patroni1`, `patroni2`, `localhost`, `127.0.0.1`.

| Surface | TLS mode |
|---|---|
| etcd peer (2380) | https with `--peer-client-cert-auth=true` |
| etcd client (2379) | https with `--client-cert-auth=true` |
| Patroni REST (8008) | https |
| PostgreSQL (5432) | `ssl=on`; pg_hba has only `hostssl` rules, so plain TCP is rejected |
| pgbackrest (8432) | https with mutual TLS; only the repo container runs a pgbackrest server, the client uses the shared `server.crt` |

---

## Working with pgbackrest

The TLS compose file runs a `pgbackrest` repo server container. Patroni
containers just run the `pgbackrest` client, which talks to the repo
server over mTLS (`repo1-host-type=tls`) and reads the local PG via
`pg1-path` only — `pg-socket-path`, `pg-user`, and `pg-database` all
default to the OS user / standard socket directory / `postgres`, so
the `[patroni]` stanza stays minimal. The repo server is a pure file
server — it has no `[patroni]` stanza, just the `[global]` repo path
and the `[global:server]` TLS listener.

You can run pgbackrest commands from any patroni node:

```sh
docker exec -u postgres patroni1 pgbackrest --stanza=patroni check
docker exec -u postgres patroni1 pgbackrest --stanza=patroni stanza-create
docker exec -u postgres patroni1 pgbackrest --stanza=patroni backup
docker exec -u postgres patroni1 pgbackrest info
```

Always run pgbackrest as `postgres` (the data dir is owned by postgres,
so peer auth over the unix socket works without a password).
`check` also confirms WAL archiving is wired up — `archive_mode=on`
and `archive_command='pgbackrest --stanza=patroni archive-push %p'`
are set in `patroni/tls.yml`, so each completed WAL segment gets
pushed to the repo container as soon as it's produced.

Note: `pgbackrest backup` can only run against the primary, and since
the `[patroni]` stanza uses `pg1-path` (local), you must run the
backup from whichever patroni container is currently primary. Fail over
with `patronictl failover` first, or accept that backups fail while
patroni2 is primary.

`stanza-create` is a one-time bootstrap per cluster (it catalogs the
current WAL location). After that, `backup` just works and you can
restore into a fresh `patroni` cluster by pointing a new container at
the same repo.

Wipe pgbackrest state separately from the cluster — its data lives in
the `pgbackrest_repo` named volume:

```sh
docker compose -f docker-compose.tls.yml down    # keeps pgbackrest_repo
docker compose -f docker-compose.tls.yml down -v # also wipes backups
```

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
  pgbackrest, and supervisor. The baked-in `patroni/solo.yml` is the solo
  config; the default entrypoint (`entrypoint/all.sh`) runs both etcd and
  Patroni together.
- `entrypoint/etcd.sh` — entrypoint for the etcd-only containers in the
  multi-node setups. Stages TLS if mounted, installs `supervisord/etcd.conf`,
  execs supervisord.
- `entrypoint/patroni.sh` — same idea for the Patroni containers. Also stages
  TLS into `/etc/pgbackrest/tls/` so pgbackrest commands can be run from
  the patroni container.
- `entrypoint/all.sh` — default entrypoint. Runs etcd + Patroni under one
  supervisord.
- `entrypoint/pgbackrest.sh` — entrypoint for the pgbackrest repo server
  container (TLS compose only). Stages TLS and execs supervisord.
- `patroni/solo.yml` — solo Patroni config (1 etcd endpoint at `127.0.0.1:2379`,
  `name: patroni1`, `connect_address` hardcoded). Baked into the image.
- `patroni/multi.yml` — multi-node plain Patroni config. Bind-mounted by
  `docker-compose.yml`.
- `patroni/tls.yml` — multi-node TLS Patroni config. Bind-mounted by
  `docker-compose.tls.yml`.
- `pgbackrest/client.conf` — pgbackrest config baked into the image.
  Patroni containers use this to talk to the pgbackrest repo server
  named `pgbackrest` over mTLS, with just `pg1-path` set explicitly
  (socket path / user / database all default).
- `pgbackrest/repo.conf` — pgbackrest config for the repo server
  container. Bind-mounted over the client config by the TLS compose.
  Pure file server: `[global]` for the repo path, `[global:server]` for
  the TLS listener, no `[patroni]` stanza.
- `supervisord/etcd.conf`, `supervisord/patroni.conf`, `supervisord/all.conf`,
  `supervisord/pgbackrest.conf` — picked by the respective entrypoints.
- `docker-compose.yml` — multi-node plain.
- `docker-compose.tls.yml` — multi-node TLS (includes the pgbackrest
  repo server).
- `docker-compose.solo.yml` — single-container plain (equivalent to variant 1).
- `tls/`, `generate-certs.sh` — generated CA and shared cert (used by TLS).
