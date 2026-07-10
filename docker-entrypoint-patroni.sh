#!/bin/sh
# Container entrypoint. If the TLS compose file has bind-mounted the host
# tls/ directory at /mnt/tls-host, copy its contents into the in-container
# location the service expects, with the strict perms PostgreSQL requires
# (private key must be mode 0600 when owned by the DB user).
set -e

if [ -d /mnt/tls-host ]; then
    mkdir -p /etc/patroni/tls
    cp /mnt/tls-host/*.crt /etc/patroni/tls/
    cp /mnt/tls-host/*.key /etc/patroni/tls/
    chown postgres:postgres /etc/patroni/tls/*
    chmod 0644 /etc/patroni/tls/*.crt
    chmod 0600 /etc/patroni/tls/*.key
fi

exec /usr/bin/supervisord -n
