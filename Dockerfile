FROM debian:stable-slim

# Single image for the whole project. Two ways to use it:
#   - 'docker run patroni-lab:latest' -> one container running one etcd
#     member and one Patroni-managed PostgreSQL. Sensible defaults below
#     make this work without any env vars.
#   - The compose files in this repo override the entrypoint per service
#     and bind-mount different patroni configs to run multi-node setups.

RUN apt-get update -y \
 && apt-get install -y --no-install-recommends \
      etcd-server etcd-client \
      postgresql-common ca-certificates gnupg \
 && /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y \
 && apt-get install -y --no-install-recommends \
      postgresql-18 patroni pgbackrest python3-etcd \
      supervisor curl jq nano sudo \
 && rm -rf /var/lib/apt/lists/* /var/cache/apt /var/cache/debconf

# Solo patroni config is baked in (1 etcd endpoint, name + connect_address
# hardcoded). Multi-node compose files bind-mount patroni/multi.yml or
# patroni/tls.yml over this file when they need the per-node config.
COPY patroni/solo.yml /etc/patroni/patroni.yml

# Default pgbackrest config in the image is the *client* config (points
# at a pgbackrest repo server named "pgbackrest"). The TLS compose file
# bind-mounts pgbackrest/repo.conf over this when running the repo
# server container; everywhere else, `pgbackrest` commands just talk to
# that server.
COPY pgbackrest/client.conf /etc/pgbackrest/pgbackrest.conf

# All four supervisord configs live in the image. Each entrypoint installs
# the one it needs into /etc/supervisor/conf.d/. supervisord-all.conf is
# the default and runs both etcd and patroni together (used by 'docker run'
# and by docker-compose.solo.yml).
COPY supervisord/etcd.conf      /etc/training/supervisord-etcd.conf
COPY supervisord/patroni.conf   /etc/training/supervisord-patroni.conf
COPY supervisord/all.conf       /etc/training/supervisord-all.conf
COPY supervisord/pgbackrest.conf /etc/training/supervisord-pgbackrest.conf

COPY entrypoint/etcd.sh      /usr/local/bin/docker-entrypoint-etcd.sh
COPY entrypoint/patroni.sh   /usr/local/bin/docker-entrypoint-patroni.sh
COPY entrypoint/all.sh       /usr/local/bin/docker-entrypoint-all.sh
COPY entrypoint/pgbackrest.sh /usr/local/bin/docker-entrypoint-pgbackrest.sh
RUN chmod +x /usr/local/bin/docker-entrypoint-*.sh \
 && mkdir -p /var/lib/postgresql/18 /var/lib/postgresql/.config/patroni /root/.config/patroni /var/lib/pgbackrest \
 && chown postgres:postgres /var/lib/postgresql/18 /var/lib/pgbackrest \
 && ln -s /etc/patroni/patroni.yml /var/lib/postgresql/.config/patroni/patronictl.yaml \
 && ln -s /etc/patroni/patroni.yml /root/.config/patroni/patronictl.yaml \
# PG's logging_collector writes its log directly into log_directory
# (i.e. /var/log/postgresql.log, not a subdir). The base image's /var/log
# is 0755 root:root, so 'other' (postgres) can't write there. Open it up
# to keep the predicted log path stable.
 && chmod 0777 /var/log

# Defaults for 'docker run' with no env vars: single-member etcd on
# localhost, single-node Patroni. The multi-node compose files override
# these via the service `environment:` keys.
ENV ETCD_NAME=etcd1 \
    ETCD_LISTEN_CLIENT_URLS=http://0.0.0.0:2379 \
    ETCD_ADVERTISE_CLIENT_URLS=http://127.0.0.1:2379 \
    ETCD_LISTEN_PEER_URLS=http://0.0.0.0:2380 \
    ETCD_INITIAL_ADVERTISE_PEER_URLS=http://127.0.0.1:2380 \
    ETCD_INITIAL_CLUSTER=etcd1=http://127.0.0.1:2380 \
    ETCD_INITIAL_CLUSTER_TOKEN=etcd-cluster-demo \
    ETCD_INITIAL_CLUSTER_STATE=new

EXPOSE 2379 5432 8008 8432

# Default entrypoint runs etcd AND patroni together. Compose files override
# this per service to docker-entrypoint-{etcd,patroni}.sh.
ENTRYPOINT ["/usr/local/bin/docker-entrypoint-all.sh"]
CMD ["/usr/bin/supervisord", "-n"]
