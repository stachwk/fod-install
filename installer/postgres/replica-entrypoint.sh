#!/bin/sh
set -eu

: "${PGDATA:=/var/lib/postgresql/18/docker}"
: "${FOD_PRIMARY_HOST:?FOD_PRIMARY_HOST is required}"
: "${FOD_PRIMARY_PORT:=5432}"
: "${FOD_REPLICATION_USER:?FOD_REPLICATION_USER is required}"
: "${FOD_REPLICATION_PASSWORD:?FOD_REPLICATION_PASSWORD is required}"
: "${FOD_REPLICA_SLOT:?FOD_REPLICA_SLOT is required}"

case "${FOD_PRIMARY_HOST}:${FOD_REPLICATION_USER}:${FOD_REPLICA_SLOT}" in
  *[!A-Za-z0-9_.:-]*) echo "Unsupported primary or replication identifier" >&2; exit 2 ;;
esac

mkdir -p "${PGDATA}"
if [ -s "${PGDATA}/PG_VERSION" ]; then
  [ -f "${PGDATA}/standby.signal" ] || {
    echo "Existing PostgreSQL data is not a verified standby; refusing to overwrite or start it" >&2
    exit 2
  }
else
  [ -z "$(find "${PGDATA}" -mindepth 1 -maxdepth 1 -print -quit)" ] || {
    echo "Replica data directory is not empty; refusing to overwrite it" >&2
    exit 2
  }
  attempt=0
  until pg_isready -h "${FOD_PRIMARY_HOST}" -p "${FOD_PRIMARY_PORT}" -U "${FOD_REPLICATION_USER}" >/dev/null 2>&1; do
    attempt=$((attempt + 1))
    [ "${attempt}" -le 120 ] || { echo "Timed out waiting for the PostgreSQL primary" >&2; exit 1; }
    sleep 1
  done
  umask 077
  export PGPASSWORD="${FOD_REPLICATION_PASSWORD}"
  pg_basebackup \
    -h "${FOD_PRIMARY_HOST}" \
    -p "${FOD_PRIMARY_PORT}" \
    -U "${FOD_REPLICATION_USER}" \
    -D "${PGDATA}" \
    -Fp -Xs -P -R -C -S "${FOD_REPLICA_SLOT}"
  unset PGPASSWORD
fi

exec /usr/local/bin/docker-entrypoint.sh postgres \
  -c hot_standby=on \
  -c hot_standby_feedback=off \
  -c max_wal_senders=64 \
  -c max_replication_slots=32
