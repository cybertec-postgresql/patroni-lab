#!/bin/sh
# Container entrypoint. If the TLS compose file has bind-mounted the host
# tls/ directory at /mnt/tls-host, copy its contents into the in-container
# location the service expects (etcd runs as root, mode 0644 is fine).
set -e

if [ -d /mnt/tls-host ]; then
    mkdir -p /etc/etcd/tls
    cp /mnt/tls-host/*.crt /etc/etcd/tls/
    cp /mnt/tls-host/*.key /etc/etcd/tls/
    chmod 0644 /etc/etcd/tls/*
fi

exec /usr/bin/supervisord -n
