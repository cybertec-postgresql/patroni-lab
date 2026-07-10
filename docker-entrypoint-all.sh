#!/bin/sh
# Entrypoint for the single-container "solo" mode: runs etcd AND patroni
# (and therefore PostgreSQL) inside the same container via one supervisord.
# If TLS material is bind-mounted at /mnt/tls-host, stage it into both
# /etc/etcd/tls/ and /etc/patroni/tls/ with the perms each consumer needs.
set -e

if [ -d /mnt/tls-host ]; then
    mkdir -p /etc/etcd/tls /etc/patroni/tls
    cp /mnt/tls-host/*.crt /etc/etcd/tls/
    cp /mnt/tls-host/*.crt /etc/patroni/tls/
    cp /mnt/tls-host/*.key /etc/etcd/tls/
    cp /mnt/tls-host/*.key /etc/patroni/tls/
    chmod 0644 /etc/etcd/tls/*
    chown postgres:postgres /etc/patroni/tls/*
    chmod 0644 /etc/patroni/tls/*.crt
    chmod 0600 /etc/patroni/tls/*.key
fi

cp /etc/training/supervisord-all.conf /etc/supervisor/conf.d/supervisord.conf

exec /usr/bin/supervisord -n
