#!/bin/sh
# Entrypoint for patroni containers. If the TLS compose has bind-mounted
# the host tls/ directory at /mnt/tls-host, stage its contents into the
# in-container location with the perms PostgreSQL requires (key files at
# 0600 owned by postgres). Then install the patroni supervisord config
# and exec supervisord.
set -e

if [ -d /mnt/tls-host ]; then
    mkdir -p /etc/patroni/tls
    cp /mnt/tls-host/*.crt /etc/patroni/tls/
    cp /mnt/tls-host/*.key /etc/patroni/tls/
    chown postgres:postgres /etc/patroni/tls/*
    chmod 0644 /etc/patroni/tls/*.crt
    chmod 0600 /etc/patroni/tls/*.key
fi

cp /etc/training/supervisord-patroni.conf /etc/supervisor/conf.d/supervisord.conf

exec /usr/bin/supervisord -n
