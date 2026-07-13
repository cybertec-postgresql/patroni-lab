#!/bin/sh
# Entrypoint for patroni containers. If the TLS compose has bind-mounted
# the host tls/ directory at /mnt/tls-host, stage its contents into the
# in-container locations with the perms each consumer needs:
#   - /etc/patroni/tls/   postgres owns the keys (mode 0600) because
#                         PostgreSQL refuses more-open key files
#   - /etc/pgbackrest/tls/ postgres owns them (mode 0600) so the
#                         pgbackrest client (invoked via docker exec -u
#                         postgres) can read them
# Then install the patroni supervisord config and exec supervisord.
set -e

if [ -d /mnt/tls-host ]; then
    mkdir -p /etc/patroni/tls
    cp /mnt/tls-host/*.crt /etc/patroni/tls/
    cp /mnt/tls-host/*.key /etc/patroni/tls/
    chown postgres:postgres /etc/patroni/tls/*
    chmod 0644 /etc/patroni/tls/*.crt
    chmod 0600 /etc/patroni/tls/*.key

    mkdir -p /etc/pgbackrest/tls
    cp /mnt/tls-host/*.crt /etc/pgbackrest/tls/
    cp /mnt/tls-host/*.key /etc/pgbackrest/tls/
    # chown the FILES too, not just the directory: `cp` from the
    # root-owned bind-mount preserves root ownership, and pgbackrest
    # refuses to read a key owned by root with group/world perms. The
    # .crt files are world-readable; only the .key files need the
    # tighter 0600 (pgbackrest: u=rw if owned by postgres).
    chown postgres:postgres /etc/pgbackrest/tls /etc/pgbackrest/tls/*
    chmod 0644 /etc/pgbackrest/tls/*.crt
    chmod 0600 /etc/pgbackrest/tls/*.key
fi

cp /etc/training/supervisord-patroni.conf /etc/supervisor/conf.d/supervisord.conf

exec /usr/bin/supervisord -n
