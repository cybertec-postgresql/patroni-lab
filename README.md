# Patroni + etcd tutorial cluster

A small sandbox for learning etcd and Patroni. Three etcd nodes form a Raft-consensus
cluster, and two Patroni nodes use it as the DCS (distributed configuration store)
to manage a PostgreSQL cluster.

There are also two single-node variants — a `solo` compose file that runs
1 etcd + 1 Patroni inside a single container, useful for the absolute
minimum to poke at.

TLS is **optional**. `docker-compose.yml` and `docker-compose.solo.yml` run
plain; `docker-compose.tls.yml` adds TLS to the multi-node setup.

**Sandbox only.** Weak passwords, no etcd users, no Patroni REST auth.
Do not run this configuration in production.

## Layout

- `Dockerfile` — single Debian image containing etcd, PostgreSQL 18, Patroni,
  and supervisor. Each container picks its role via the entrypoint set in
  compose.
- `docker-entrypoint-etcd.sh` — entrypoint for the etcd-only containers in
  the multi-node setup. Stages TLS if mounted, installs supervisord-etcd.conf,
  execs supervisord.
- `docker-entrypoint-patroni.sh` — same idea for the Patroni containers.
- `docker-entrypoint-all.sh` — entrypoint for the solo container. Stages TLS
  for both etcd and Patroni, installs supervisord-all.conf (which runs both
  `etcd` and `patroni` under one supervisord), execs supervisord.
- `patroni.yml` — plain multi-node Patroni config, baked into the image.
- `patroni.tls.yml` — TLS multi-node Patroni config, bind-mounted over the
  plain one by the TLS compose file.
- `patroni.solo.yml` — single-node Patroni config (one etcd endpoint on
  127.0.0.1), bind-mounted over the plain one by the solo compose file.
- `supervisord-etcd.conf` — runs `etcd` inside each etcd container.
- `supervisord-patroni.conf` — runs `patroni /etc/patroni/patroni.yml`
  (as the `postgres` user) inside each Patroni container.
- `supervisord-all.conf` — runs both `etcd` and `patroni`, used by solo.
- `docker-compose.yml` — multi-node plain (default).
- `docker-compose.tls.yml` — multi-node TLS, standalone.
- `docker-compose.solo.yml` — single-node plain (one container).
- `tls/`, `generate-certs.sh` — generated CA and shared cert (used by TLS).

## Multi-node — plain mode (default)

```sh
docker compose build
docker compose up -d
docker compose ps
```

The first patroni node to start initializes the PostgreSQL cluster and becomes
the leader; the second joins as a replica. This takes ~10–20 seconds.

Watch logs, inspect etcd and Patroni, and connect to PostgreSQL the usual way:

```sh
docker compose logs -f patroni1
docker exec -it etcd1 etcdctl member list -w table
docker exec -it patroni1 patronictl -c /etc/patroni/patroni.yml list
docker exec -it -u postgres patroni1 psql
docker exec -it -u postgres patroni2 psql
```

## Multi-node — TLS mode

Same image, separate compose file. The TLS file bind-mounts `./tls/` onto
`/mnt/tls-host:ro`; the entrypoint scripts stage the certs into
`/etc/etcd/tls/` and `/etc/patroni/tls/` with the perms each service needs
(key files become mode 0600 owned by `postgres` because that's what
PostgreSQL demands). It also bind-mounts `./patroni.tls.yml` over the
in-image plain patroni config.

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

## Solo mode — single container, plain

A single container that runs one etcd member and one Patroni-managed
PostgreSQL, both under the same supervisord. The bare minimum to poke at.

```sh
docker compose -f docker-compose.solo.yml up -d
docker compose -f docker-compose.solo.yml ps
```

Ports 5432, 8008 and 2379 are exposed on `127.0.0.1` so you can talk to
the container from the host without `docker exec`:

```sh
psql -h 127.0.0.1 -p 5432 -U postgres            # password: postgres
curl -s http://127.0.0.1:8008/cluster | jq
docker exec patroni etcdctl --endpoints=http://127.0.0.1:2379 endpoint health
```

(The first one requires `psql` on the host. If you don't have it, use
`docker exec -u postgres patroni psql` and skip the host port.)

To get a shell inside the container:

```sh
docker exec -it -u postgres patroni psql        # postgres shell
docker exec -it patroni bash                    # root shell, full access
```

To wipe and restart:

```sh
docker compose -f docker-compose.solo.yml down -v
```

## Wipe and restart

```sh
docker compose down -v                          # multi-node plain
docker compose -f docker-compose.tls.yml down -v   # multi-node TLS
docker compose -f docker-compose.solo.yml down -v   # solo
```
