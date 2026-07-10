FROM debian:stable-slim

# Single image for the whole cluster. Each container picks its role via
# the entrypoint set in compose (docker-entrypoint-etcd.sh or
# docker-entrypoint-patroni.sh); the entrypoint installs the matching
# supervisord config and (in TLS mode) stages certs from /mnt/tls-host.

RUN apt-get update -y \
 && apt-get install -y --no-install-recommends \
      etcd-server etcd-client \
      postgresql-common ca-certificates gnupg \
 && /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y \
 && apt-get install -y --no-install-recommends \
      postgresql-18 patroni python3-etcd \
      supervisor curl jq nano sudo \
 && rm -rf /var/lib/apt/lists/* /var/cache/apt /var/cache/debconf

# Plain patroni config is baked in; the TLS compose file bind-mounts
# patroni.tls.yml on top of it.
COPY patroni.yml /etc/patroni/patroni.yml

# Both supervisord configs live in the image. Each entrypoint installs
# the one it needs into /etc/supervisor/conf.d/. supervisord-all.conf is
# used by the solo compose file to run both etcd and patroni together.
COPY supervisord-etcd.conf    /etc/training/supervisord-etcd.conf
COPY supervisord-patroni.conf /etc/training/supervisord-patroni.conf
COPY supervisord-all.conf     /etc/training/supervisord-all.conf

COPY docker-entrypoint-etcd.sh    /usr/local/bin/
COPY docker-entrypoint-patroni.sh /usr/local/bin/
COPY docker-entrypoint-all.sh     /usr/local/bin/
RUN chmod +x /usr/local/bin/docker-entrypoint-*.sh \
 && mkdir -p /var/lib/postgresql/18 /var/lib/postgresql/.config/patroni /root/.config/patroni \
 && chown postgres:postgres /var/lib/postgresql/18 \
 && ln -s /etc/patroni/patroni.yml /var/lib/postgresql/.config/patroni/patronictl.yaml \
 && ln -s /etc/patroni/patroni.yml /root/.config/patroni/patronictl.yaml

CMD ["/usr/bin/supervisord", "-n"]
