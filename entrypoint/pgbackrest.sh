#!/bin/sh
# Entrypoint for the pgbackrest repo server container. Stages TLS certs
# from /mnt/tls-host into /etc/pgbackrest/tls/ and ensures the repo data
# directory exists with permissions matching the postgres user that
# supervisord will switch to before exec'ing pgbackrest.
set -e

mkdir -p /var/lib/pgbackrest
chown postgres:postgres /var/lib/pgbackrest

if [ -d /mnt/tls-host ]; then
    mkdir -p /etc/pgbackrest/tls
    cp /mnt/tls-host/*.crt /etc/pgbackrest/tls/
    cp /mnt/tls-host/*.key /etc/pgbackrest/tls/
    # chown the FILES too, not just the directory: `cp` from the
    # root-owned bind-mount preserves root ownership, and pgbackrest
    # refuses to read a key owned by root with group/world perms.
    # The repo server runs as postgres, so the keys must be postgres-owned
    # with mode 0600.
    chown postgres:postgres /etc/pgbackrest/tls /etc/pgbackrest/tls/*
    chmod 0644 /etc/pgbackrest/tls/*.crt
    chmod 0600 /etc/pgbackrest/tls/*.key
fi

cp /etc/training/supervisord-pgbackrest.conf /etc/supervisor/conf.d/supervisord.conf

exec /usr/bin/supervisord -n
