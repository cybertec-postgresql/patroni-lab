# Patroni + etcd tutorial cluster

A small sandbox for learning etcd and Patroni. The image is set up so the
simplest possible command — `docker run training:latest` — starts a working
1-etcd + 1-Patroni stack with no environment variables and no config files.
The compose files in this repo build on the same image to run multi-node
and/or TLS setups.

**Sandbox only.** Weak passwords, no etcd users, no Patroni REST auth.
Do not run this configuration in production.

## Layout

- `Dockerfile` — single Debian image containing etcd, PostgreSQL 18, Patroni,
  and supervisor. The default baked-in `patroni.yml` is the solo config, and
  the default entrypoint runs both etcd and Patroni together. Multi-node
  compose files override the entrypoint per service and bind-mount a different
  patroni config.
- `docker-entrypoint-etcd.sh` — entrypoint for the etcd-only containers in
  the multi-node setup. Stages TLS if mounted, installs supervisord-etcd.conf,
  execs supervisord.
- `docker-entrypoint-patroni.sh` — same idea for the Patroni containers.
- `docker-entrypoint-all.sh` — entrypoint for the solo container and the
  default for the image. Runs both etcd and Patroni via one supervisord.
- `patroni.yml` — solo Patroni config (1 etcd endpoint at 127.0.0.1:2379,
  `name: patroni1`, `connect_address` hardcoded). Baked into the image so
  `docker run` works without env vars.
- `patroni.multi.yml` — multi-node plain Patroni config. The multi-node
  plain compose file bind-mounts it over the baked-in solo config.
- `patroni.tls.yml` — multi-node TLS Patroni config. The TLS compose file
  bind-mounts it.
- `supervisord-etcd.conf`, `supervisord-patroni.conf`, `supervisord-all.conf`
  — picked by the respective entrypoints.
- `docker-compose.yml` — multi-node plain (default).
- `docker-compose.tls.yml` — multi-node TLS.
- `docker-compose.solo.yml` — single-container plain (equivalent to `docker run`).
- `tls/`, `generate-certs.sh` — generated CA and shared cert (used by TLS).

## Quick start — `docker run` (no compose)

The image is solo-by-default. Build it once, then:

```sh
docker build -t training:latest .
docker run -d --name training \
  -p 5432:5432 -p 8008:8008 -p 2379:2379 \
  -v training_pg:/var/lib/postgresql/18 \
  -v training_etcd:/var/lib/etcd \
  training:latest
```

After ~15s you can connect from the host:

```sh
PGPASSWORD=postgres psql -h 127.0.0.1 -U postgres        # PostgreSQL
curl -s http://127.0.0.1:8008/cluster | jq               # Patroni REST
docker exec training etcdctl endpoint health              # etcd via the in-container CLI
```

PostgreSQL password is `postgres` (and so are the other sandbox creds; see
`patroni.yml`). To get inside the container:

```sh
docker exec -it -u postgres training psql               # postgres shell
docker exec -it training bash                           # root shell
```

Tear down:

```sh
docker stop training && docker rm training
docker volume rm training_pg training_etcd
```

## Multi-node — plain mode (default)

The same image, but compose splits etcd and Patroni across multiple
containers and bind-mounts `patroni.multi.yml` so each node has the right
`etcd3.hosts` list.

```sh
docker compose build
docker compose up -d
docker compose ps
```

The first Patroni node initializes the PostgreSQL cluster and becomes the
leader; the second joins as a replica. This takes ~10–20 seconds.

```sh
docker compose logs -f patroni1
docker exec -it etcd1 etcdctl member list -w table
docker exec -it patroni1 patronictl -c /etc/patroni/patroni.yml list
docker exec -it -u postgres patroni1 psql
docker exec -it -u postgres patroni2 psql   # the replica
```

## Multi-node — TLS mode

Same image, separate compose file. `docker-compose.tls.yml` bind-mounts
`./tls/` onto `/mnt/tls-host:ro`; the entrypoint scripts stage the certs
into `/etc/etcd/tls/` and `/etc/patroni/tls/` with the perms each service
needs (key files become mode 0600 owned by `postgres` because that's what
PostgreSQL demands). It also bind-mounts `./patroni.tls.yml` over the
in-image solo patroni config.

```sh
./generate-certs.sh                              # only if tls/ doesn't exist yet
docker compose build                             # builds the shared image
docker compose -f docker-compose.tls.yml up -d
docker compose -f docker-compose.tls.yml ps
```

The two files use the same container names and named volumes, so `down -v`
one before `up` of the other.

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

Regenerate certs without rebuilding the image:

```sh
./generate-certs.sh
docker compose -f docker-compose.tls.yml restart
```

CA is good for 10 years, leaf cert for 1 year.

## Solo mode (compose equivalent of `docker run`)

Same as the `docker run` form above, but driven by compose so you can
`docker compose logs -f` etc. No env vars, no bind-mounted config — the
baked-in solo config and the ENV defaults from the Dockerfile do all the
work.

```sh
docker compose -f docker-compose.solo.yml up -d
docker compose -f docker-compose.solo.yml ps
```

To wipe:

```sh
docker compose -f docker-compose.solo.yml down -v
```

## Wipe and restart

```sh
docker compose down -v                                  # multi-node plain
docker compose -f docker-compose.tls.yml down -v        # multi-node TLS
docker compose -f docker-compose.solo.yml down -v       # solo
```
