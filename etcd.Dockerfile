FROM debian:stable-slim

RUN apt-get update -y \
 && apt-get install -y --no-install-recommends \
      etcd-server etcd-client supervisor curl jq nano \
 && rm -rf /var/lib/apt/lists/* /var/cache/apt /var/cache/debconf

COPY supervisord-etcd.conf /etc/supervisor/conf.d/supervisord.conf

# Shared TLS material for both server (peer + client) and client roles.
# The same single cert is used on every etcd node and as the patroni client
# cert, see generate-certs.sh. Mode 0644 because etcd runs as root inside
# this image.
COPY tls/ /etc/etcd/tls/
RUN chmod 0644 /etc/etcd/tls/*

CMD ["/usr/bin/supervisord", "-n"]
