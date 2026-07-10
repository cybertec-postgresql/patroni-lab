FROM debian:stable-slim

RUN apt-get update -y \
 && apt-get install -y --no-install-recommends \
      etcd-server etcd-client supervisor curl jq nano \
 && rm -rf /var/lib/apt/lists/* /var/cache/apt /var/cache/debconf

COPY supervisord-etcd.conf /etc/supervisor/conf.d/supervisord.conf
COPY docker-entrypoint-etcd.sh /usr/local/bin/docker-entrypoint-etcd.sh
RUN chmod +x /usr/local/bin/docker-entrypoint-etcd.sh

ENTRYPOINT ["/usr/local/bin/docker-entrypoint-etcd.sh"]
CMD ["/usr/bin/supervisord", "-n"]
