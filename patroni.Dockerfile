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

# Shared TLS material: same single cert is used as the etcd client cert,
# the Patroni REST server cert, and the PostgreSQL server cert.
# PostgreSQL refuses to start if the private key has any group or world
# access bits when owned by the DB user, so the key gets mode 0600.
COPY tls/ /etc/patroni/tls/
RUN chown postgres:postgres /etc/patroni/tls/* \
 && chmod 0644 /etc/patroni/tls/ca.crt /etc/patroni/tls/server.crt \
 && chmod 0600 /etc/patroni/tls/server.key /etc/patroni/tls/ca.key

COPY supervisord-patroni.conf /etc/supervisor/conf.d/supervisord.conf

CMD ["/usr/bin/supervisord", "-n"]
