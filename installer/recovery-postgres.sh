#!/bin/bash
# Waliduj pojedynczy wynik zapytania o schemat, bez polaczenia z baza.
recovery_schema_compatible() {
  [[ $# == 2 ]] || return 2
  local result="$1" version="$2" minimum first
  local pattern='^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$'
  [[ "$version" =~ $pattern ]] || return 2
  [[ "$result" =~ ^44\|([^\|]+)\|false$ ]] || return 1
  minimum="${BASH_REMATCH[1]}"
  [[ "$minimum" =~ $pattern ]] || return 1
  # Porownanie numeryczne wersji, niezalezne od ustawien regionalnych.
  first="$(printf '%s\n%s\n' "$minimum" "$version" | LC_ALL=C sort -V | head -n1)" || return 1
  [[ "$first" == "$minimum" ]]
}

# Ogranicz czas pojedynczego procesu bez zaleznosci od coreutils timeout.
# Popen nie uruchamia powloki; sygnaly trafiaja do procesu potomnego.
recovery_bounded_command() {
  /usr/bin/python3 -c '
import subprocess
import sys

try:
    limit, grace = map(float, sys.argv[1:3])
    if not (0 < limit <= 300 and 0 < grace <= 30):
        sys.exit(125)
    proc = subprocess.Popen(sys.argv[3:])
    try:
        rc = proc.wait(timeout=limit)
    except subprocess.TimeoutExpired:
        # Najpierw pozwol procesowi zakonczyc sie lagodnie.
        proc.terminate()
        try:
            proc.wait(timeout=grace)
        except subprocess.TimeoutExpired:
            # Wymus zakonczenie procesu ignorujacego SIGTERM.
            proc.kill()
            proc.wait()
        sys.exit(124)
    sys.exit(rc if rc >= 0 else 128 - rc)
except (OSError, ValueError, IndexError):
    sys.exit(125)
' "$@"
}

# Uzyj jawnego adresu i konta klienta; haslo dostarcza chroniony PGPASSFILE.
# Nie korzystaj z domyslnego lokalnego gniazda ani z profilu psql.
recovery_postgres_ready() (
  [[ $# == 7 ]] || return 2
  local host="$1" port="$2" db="$3" user="$4" schema="$5" version="$6" passfile="$7" result
  [[ "$host" =~ ^[a-zA-Z0-9._:%-]+$ && "$port" =~ ^[0-9]{1,5}$ ]] || return 2
  (( 10#$port >= 1 && 10#$port <= 65535 )) || return 2
  [[ "$db" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ && "$user" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ && "$schema" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]] || return 2
  [[ "$passfile" == /* && -f "$passfile" && ! -L "$passfile" ]] || return 2
  [[ "$(stat -c '%u:%a' "$passfile")" == "$(id -u):600" ]] || return 2
  # Usun odziedziczone ustawienia libpq, aby nie zmienily celu polaczenia.
  result="$(recovery_bounded_command 15 2 /usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C PGPASSFILE="$passfile" PGCONNECT_TIMEOUT=5 \
    PGOPTIONS='-c default_transaction_read_only=on -c statement_timeout=5000' \
    /usr/bin/psql -Xw -v ON_ERROR_STOP=1 -h "$host" -p "$port" -U "$user" -d "$db" -Atqc \
    "SELECT schema_number::text || '|' || minimum_client_version || '|' || upgrade_in_progress::text FROM \"$schema\".schema_version")" || return 1
  recovery_schema_compatible "$result" "$version"
)
