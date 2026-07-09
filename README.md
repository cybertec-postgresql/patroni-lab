# Patroni + etcd tutorial cluster

A small sandbox for learning etcd and Patroni. Three etcd nodes form a Raft-consensus
cluster, and two Patroni nodes use it as the DCS (distributed configuration store)
to manage a PostgreSQL cluster.

**Sandbox only.** No TLS, no etcd authentication, no Patroni REST auth, weak passwords,
no host port mappings. Do not run this configuration in production.

## Layout

- `etcd.Dockerfile` — Debian + etcd-server + etcd-client + supervisor
- `patroni.Dockerfile` — Debian + PGDG PostgreSQL 18 + Patroni + supervisor
- `patroni.yml` — single shared Patroni config used by both patroni nodes
- `supervisord-etcd.conf` — runs `etcd` inside each etcd container
- `supervisord-patroni.conf` — runs `patroni /etc/patroni/patroni.yml` (as the `postgres` user) inside each patroni container
- `docker-compose.yml` — five services on a single `cluster` bridge network

Per-node identity (the `name` field and the `*_connect_address` values) is set
through `PATRONI_*` env vars in compose; the YAML is identical on both nodes.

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

## Wipe and restart

```sh
docker compose down -v   # -v also removes the named volumes
docker compose up -d
```
