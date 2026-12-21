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

# Kontroluj baze z obrazu i sieci zweryfikowanego klienta.
# Wywoluj dopiero po kontroli tozsamosci klienta; nie uruchamiaj FUSE.
recovery_postgres_docker_ready() (
  set +x
  [[ $# == 3 ]] || return 2
  local id="$1" schema="$2" version="$3" image network config line key value
  local host= port= db= user= password= probe token probe_id result rc=0
  local -A seen=()
  [[ "$id" =~ ^[a-f0-9]{64}$ && "$schema" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]] || return 2
  [[ "$version" =~ ^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$ ]] || return 2
  image="$(recovery_bounded_command 10 2 /usr/bin/docker inspect -f '{{.Image}}' "$id")" || return 1
  [[ "$image" =~ ^sha256:[a-f0-9]{64}$ ]] || return 1
  network="$(recovery_bounded_command 10 2 /usr/bin/docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{println $k}}{{end}}' "$id")" || return 1
  [[ "$network" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ && "$network" != host && "$network" != none ]] || return 1
  config="$(recovery_bounded_command 10 2 /usr/bin/docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$id")" || return 1
  while IFS= read -r line; do
    key="${line%%=*}"
    value="${line#*=}"
    case "$key" in
      FOD_PG_HOST|FOD_PG_PORT|FOD_PG_DATABASE|FOD_PG_USER|FOD_PG_PASSWORD)
        [[ "$line" == *=* && -z "${seen[$key]:-}" ]] || return 1
        seen[$key]=1
        case "$key" in
          FOD_PG_HOST) host="$value" ;;
          FOD_PG_PORT) port="$value" ;;
          FOD_PG_DATABASE) db="$value" ;;
          FOD_PG_USER) user="$value" ;;
          FOD_PG_PASSWORD) password="$value" ;;
        esac ;;
    esac
  done <<<"$config"
  unset config line value
  [[ "$host" =~ ^[a-zA-Z0-9._:%-]+$ && "$port" =~ ^[0-9]{1,5}$ ]] || return 1
  (( 10#$port >= 1 && 10#$port <= 65535 )) || return 1
  [[ "$db" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ && "$user" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ && -n "$password" ]] || return 1
  IFS= read -r token </proc/sys/kernel/random/uuid || return 1
  [[ "$token" =~ ^[a-f0-9-]{36}$ ]] || return 1
  probe="fod-sql-probe-$token"
  # Sprzataj tylko kontener oznaczony unikalnym tokenem tej proby.
  cleanup_probe() {
    local found
    found="$(recovery_bounded_command 10 2 /usr/bin/docker ps -aq --no-trunc --filter "label=org.fod.recovery.probe=$token")" || return 1
    [[ -n "$found" ]] || return 0
    [[ "$found" =~ ^[a-f0-9]{64}$ && "$found" != "$id" ]] || return 1
    recovery_bounded_command 10 2 /usr/bin/docker rm -f "$found" >/dev/null
  }
  trap 'cleanup_probe || echo "FOD SQL probe cleanup failed: $probe" >&2' EXIT
  trap 'exit 1' HUP INT TERM
  probe_id="$(recovery_bounded_command 10 2 /usr/bin/docker create -i --name "$probe" \
    --label "org.fod.recovery.probe=$token" --pull never --network "$network" \
    --read-only --cap-drop ALL --security-opt no-new-privileges \
    --entrypoint /bin/sh "$image" -c '
      IFS= read -r PGPASSWORD || exit 1
      [ -n "$PGPASSWORD" ] || exit 1
      export PGPASSWORD PGCONNECT_TIMEOUT=5
      export PGOPTIONS="-c default_transaction_read_only=on -c statement_timeout=5000"
      exec /usr/bin/timeout -k 2 15 /usr/bin/psql -Xw -v ON_ERROR_STOP=1 \
        -h "$1" -p "$2" -U "$3" -d "$4" -Atqc "$5"
    ' sh "$host" "$port" "$user" "$db" \
    "SELECT schema_number::text || '|' || minimum_client_version || '|' || upgrade_in_progress::text FROM \"$schema\".schema_version")" || return 1
  [[ "$probe_id" =~ ^[a-f0-9]{64}$ && "$probe_id" != "$id" ]] || return 1
  result="$(recovery_bounded_command 25 2 /usr/bin/docker start -ai "$probe_id" <<<"$password")" || rc=1
  unset password
  cleanup_probe || return 1
  trap - EXIT
  (( rc == 0 )) || return 1
  recovery_schema_compatible "$result" "$version"
)
