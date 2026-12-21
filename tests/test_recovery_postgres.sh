#!/bin/bash
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
source "$ROOT/installer/recovery-postgres.sh" || exit 1
recovery_schema_compatible '44|3.5.28|false' 3.5.28 || exit 1
recovery_schema_compatible '44|3.5.9|false' 3.5.28 || exit 1
recovery_schema_compatible '44|3.5.28|false' 3.5.100 || exit 1
for result in '43|3.5.28|false' '45|3.5.28|false' '44|3.5.29|false' '44|3.5.28|true' '44|03.5.28|false' '44|3.5|false' '' UNKNOWN $'44|3.5.28|false\n44|3.5.28|false'; do
  if recovery_schema_compatible "$result" 3.5.28; then
    echo "FAIL: accepted $result" >&2
    exit 1
  fi
done
if recovery_schema_compatible '44|3.5.28|false' invalid; then exit 1; fi
if recovery_schema_compatible; then exit 1; fi
echo "OK recovery PostgreSQL schema"

# Symuluj transport bez kontaktu z rzeczywista baza.
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
touch "$TMP/pass" || exit 1
chmod 600 "$TMP/pass" || exit 1
recovery_bounded_command() {
  [[ "$*" == "15 2 /usr/bin/env -i "* && "$*" == *"PGCONNECT_TIMEOUT=5"* && "$*" == *"default_transaction_read_only=on"* && "$*" == *"statement_timeout=5000"* && "$*" == *"/usr/bin/psql -Xw"* && "$*" == *"-h db.example -p 5432 -U foduser -d foddbname"* ]] || return 1
  printf '%s\n' "${MOCK_RESULT:-44|3.5.28|false}"
  return "${MOCK_RC:-0}"
}
probe() { recovery_postgres_ready db.example 5432 foddbname foduser fod 3.5.28 "$TMP/pass"; }
probe || exit 1
if MOCK_RC=124 probe; then exit 1; fi
if MOCK_RESULT='44|3.5.28|true' probe; then exit 1; fi
if recovery_postgres_ready db.example 65536 foddbname foduser fod 3.5.28 "$TMP/pass"; then exit 1; fi
chmod 644 "$TMP/pass" || exit 1
if probe; then exit 1; fi
echo "OK recovery PostgreSQL probe"
