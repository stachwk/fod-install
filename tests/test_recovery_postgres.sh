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
