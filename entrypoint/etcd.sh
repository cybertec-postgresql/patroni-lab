#!/bin/sh
# Entrypoint for etcd containers. If the TLS compose has bind-mounted the
# host tls/ directory at /mnt/tls-host, stage its contents into the
# in-container location etcd expects (etcd runs as root, mode 0644 fine).
# Then install the etcd supervisord config and exec supervisord.
set -e

if [ -d /mnt/tls-host ]; then
    mkdir -p /etc/etcd/tls
    cp /mnt/tls-host/*.crt /etc/etcd/tls/
    cp /mnt/tls-host/*.key /etc/etcd/tls/
    chmod 0644 /etc/etcd/tls/*
fi

cp /etc/training/supervisord-etcd.conf /etc/supervisor/conf.d/supervisord.conf

exec /usr/bin/supervisord -n
