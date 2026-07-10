FROM debian:stable-slim

RUN apt-get update -y \
 && apt-get install -y --no-install-recommends \
      postgresql-common ca-certificates gnupg \
 && /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y \
 && apt-get install -y --no-install-recommends \
      postgresql-18 patroni python3-etcd nano sudo supervisor curl jq \
 && rm -rf /var/lib/apt/lists/* /var/cache/apt /var/cache/debconf

COPY patroni.yml /etc/patroni/patroni.yml

RUN mkdir -p /root/.config/patroni /var/lib/postgresql/.config/patroni /var/lib/postgresql/18 \
 && chown postgres:postgres /var/lib/postgresql/18 \
 && ln -s /etc/patroni/patroni.yml /root/.config/patroni/patronictl.yaml \
 && ln -s /etc/patroni/patroni.yml /var/lib/postgresql/.config/patroni/patronictl.yaml

COPY supervisord-patroni.conf /etc/supervisor/conf.d/supervisord.conf
COPY docker-entrypoint-patroni.sh /usr/local/bin/docker-entrypoint-patroni.sh
RUN chmod +x /usr/local/bin/docker-entrypoint-patroni.sh

# Plain patroni.yml is baked in. The TLS compose file bind-mounts
# patroni.tls.yml on top of it.
ENTRYPOINT ["/usr/local/bin/docker-entrypoint-patroni.sh"]
CMD ["/usr/bin/supervisord", "-n"]
