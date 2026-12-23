#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
mkdir "$TMP/bin" "$TMP/units"
export PATH="$TMP/bin:$PATH" CALL_LOG="$TMP/calls"
export FOD_INSTALL_SYSTEMD_DIR="$TMP/units" FOD_INSTALL_LOCK_FILE="$TMP/lock"
export TEST_PASSWORD='remote-test-secret!"$FOD_VAR#:=@%'
printf '%s\n' "$TEST_PASSWORD" >"$TMP/password"
chmod 0600 "$TMP/password"
: >"$CALL_LOG"
cat >"$TMP/bin/docker" <<'MOCK'
#!/bin/bash
set -eu
printf 'docker %s\n' "$*" >>"$CALL_LOG"
case "$1 ${2:-}" in
  'buildx imagetools') echo 'Digest: sha256:328fafa639fbf23e887722ebce85fc9941ea2910cf969ae46b00fbd6a4c94f59' ;;
  'image inspect') echo '3.5.28|client' ;;
  'network inspect') [[ "${network_ok:-yes}" == yes ]] && echo client-bridge ;;
  'inspect -f')
    [[ "${legacy:-no}" == yes && "${*: -1}" == legacy-pg ]]
    [[ "$3" == '{{.State.Running}}' ]] && echo true || echo healthy ;;
  'exec -e')
    [[ "${legacy:-no}" == yes ]]
    if [[ "$*" == *pg_database* ]]; then echo EXISTS; else echo '44|3.5.22|false'; fi ;;
  'exec legacy-pg')
    [[ "${legacy:-no}" == yes ]]
    echo legacy-password ;;
  'compose version'|'info '|'pull '*|'run --rm'|'compose --env-file') ;;
  *) exit 99 ;;
esac
MOCK
cat >"$TMP/bin/psql" <<'MOCK'
#!/bin/bash
set -eu
printf 'psql %s\n' "$*" >>"$CALL_LOG"
[[ "$PGPASSWORD" == "$TEST_PASSWORD" && "$PGPASSFILE" == /dev/null && "$PGCONNECT_TIMEOUT" == 5 ]]
[[ "$PGOPTIONS" == '-c default_transaction_read_only=on -c statement_timeout=5000' ]]
[[ "$*" == *'-X -w -v ON_ERROR_STOP=1 -h pg.example.test -p 25432 -U app_role '* ]]
[[ -z "${PGHOSTADDR:-}${PGSERVICE:-}" ]]
case "${scenario:-ok}:$*" in
  auth:*|offline:*) printf 'simulated failure %s\n' "$PGPASSWORD" >&2; exit 2 ;;
  missing:*pg_database*) echo ABSENT ;;
  *pg_database*) [[ "$*" == *'-d postgres '* ]]; echo EXISTS ;;
  *schema_version*) [[ "$*" == *'-d test_db '* ]]
    case "${scenario:-ok}" in
      schema) echo '43|3.5.22|false' ;;
      migrating) echo '44|3.5.22|true' ;;
      minimum) echo '44|3.5.29|false' ;;
      ambiguous) printf '44|3.5.22|false\n44|3.5.22|false\n' ;;
      query) exit 3 ;;
      *) echo '44|3.5.22|false' ;;
    esac ;;
  *) exit 99 ;;
esac
MOCK
for cmd in mount systemctl; do
  cat >"$TMP/bin/$cmd" <<'MOCK'
#!/bin/bash
printf '%s %s\n' "${0##*/}" "$*" >>"$CALL_LOG"
MOCK
done
for cmd in mountpoint findmnt; do printf '#!/bin/bash\nexit 1\n' >"$TMP/bin/$cmd"; done
chmod +x "$TMP/bin/"*
base=("$ROOT/fod.install" install client --target "$TMP/client" --mount-dir "$TMP/mount"
      --mode readonly --pg-port 25432 --pg-database test_db --pg-user app_role --network client-bridge)
endpoint=(--pg-host pg.example.test)
credential=(--pg-password-file "$TMP/password")
reject() {
  local error=$1; shift
  if "$@" >"$TMP/out" 2>&1; then echo "Unexpected success: $error" >&2; exit 1; fi
  grep -Fq -- "$error" "$TMP/out"
  if grep -Fq -- "$TEST_PASSWORD" "$TMP/out" "$CALL_LOG"; then
    echo 'Password exposed in test output' >&2; exit 1
  fi
  [[ ! -e "$TMP/client" && ! -e "$TMP/mount" && ! -e "$TMP/lock" ]]
  [[ -z "$(ls -A "$TMP/units")" ]]
  if grep -Eq '^(mount |systemctl |docker (pull|run|exec|inspect)( |$))' "$CALL_LOG"; then exit 1; fi
}
"${base[@]}" "${endpoint[@]}" "${credential[@]}" --dry-run >"$TMP/out"
grep -Fq 'DRY RUN:' "$TMP/out"
[[ ! -s "$CALL_LOG" ]]
reject 'requires --pg-password-file' "${base[@]}" "${endpoint[@]}" --apply
reject 'Choose either' "${base[@]}" "${endpoint[@]}" "${credential[@]}" --pg-container legacy-pg
reject 'requires a new install client' "${base[@]}" "${credential[@]}"
ln -s "$TMP/password" "$TMP/linked-password"
ln -s "$TMP" "$TMP/linked-dir"
mkdir -m 0777 "$TMP/writable"
cp -p "$TMP/password" "$TMP/writable/password"
mkfifo -m 0600 "$TMP/fifo"
for file in missing-password linked-password linked-dir/password writable/password fifo ./password; do
  reject 'Missing or unsafe' "${base[@]}" "${endpoint[@]}" --pg-password-file "$TMP/$file"
done
for value in '' 'first\nsecond\n' 'secret\0hidden' 'secret\r\n' 'with space' 'with\\slash' "'starts-with-quote"; do
  (umask 077; printf '%b' "$value" >"$TMP/bad-password")
  reject 'Missing or unsafe' "${base[@]}" "${endpoint[@]}" --pg-password-file "$TMP/bad-password"
done
chmod 0644 "$TMP/password"
reject 'Missing or unsafe' "${base[@]}" "${endpoint[@]}" "${credential[@]}"
chmod 0600 "$TMP/password"

if (( EUID != 0 )); then
  echo 'PASS remote dry-run and credential checks. SKIP root apply cases.'
  exit 0
fi
[[ "${FOD_TEST_ISOLATED:-}" == 1 && -c /dev/fuse && ! -S /run/docker.sock && ! -S /run/systemd/private ]] ||
  { echo 'Run root cases in an isolated namespace with mocked devices and services.' >&2; exit 1; }
[[ "$(stat -c '%u:%a' /tmp/fod-foreign-password)" =~ ^[1-9][0-9]*:600$ ]]
reject 'Missing or unsafe' "${base[@]}" "${endpoint[@]}" --pg-password-file /tmp/fod-foreign-password
for scenario in auth offline missing schema migrating minimum ambiguous query; do
  case "$scenario" in
    auth|offline) error='PostgreSQL connection, authentication or database lookup failed' ;;
    missing) error='database preflight is ABSENT' ;;
    schema|migrating) error='Incompatible FOD schema' ;;
    minimum) error='older than schema minimum' ;;
    ambiguous) error='unknown or ambiguous' ;;
    query) error='FOD schema query failed' ;;
  esac
  : >"$CALL_LOG"
  scenario="$scenario" reject "$error" "${base[@]}" "${endpoint[@]}" "${credential[@]}" --apply
done
: >"$CALL_LOG"
network_ok=no reject 'Docker client network is missing' "${base[@]}" "${endpoint[@]}" "${credential[@]}" --apply
: >"$CALL_LOG"
reject 'Writable installation parent' "${base[@]}" "${endpoint[@]}" "${credential[@]}" \
  --mount-dir "$TMP/writable/mount" --apply
[[ ! -e "$TMP/writable/mount" ]]
: >"$CALL_LOG"
PGHOSTADDR=127.0.0.1 PGSERVICE=ignored "${base[@]}" "${endpoint[@]}" "${credential[@]}" --apply >"$TMP/out"
[[ "$(grep -c '^psql ' "$CALL_LOG")" == 2 ]]
if grep -Eq '^docker (inspect|exec) ' "$CALL_LOG"; then exit 1; fi
if grep -Fq "$TEST_PASSWORD" "$TMP/out" "$CALL_LOG" "$TMP/units/"*; then exit 1; fi
grep -Fxq 'force_read_only = true' "$TMP/client/fod.ini"
grep -Fxq 'FOD_PG_HOST=pg.example.test' "$TMP/client/.env"
grep -Fxq 'FOD_PG_PASSWORD="remote-test-secret!\"$$FOD_VAR#:=@%"' "$TMP/client/.env"
[[ "$(stat -c '%a' "$TMP/client/.env")" == 600 ]]
grep -Fq 'FOD_MOUNT_SESSION_LOCK: /run/fod/mount-session.lock' "$TMP/client/compose.override.yaml"
[[ -f "$TMP/client/fod-mount-session.lock" ]]
unit=("$TMP/units"/fod-compose-*.service)
if grep -Fq 'docker inspect' "${unit[@]}"; then exit 1; fi
grep -Fxq 'Restart=no' "${unit[@]}"
grep -Eq '^ExecStart=/usr/local/libexec/fod/client-wait-v1.sh ' "${unit[@]}"
grep -Eq '^ExecStop=.* stop -t -1 fod$' "${unit[@]}"

for mode in local combined; do
  : >"$CALL_LOG"
  host=()
  [[ "$mode" == local ]] || host=("${endpoint[@]}")
  legacy=yes "${base[@]}" --target "$TMP/$mode" --mount-dir "$TMP/$mode-mount" \
    --pg-container legacy-pg "${host[@]}" --apply >"$TMP/out"
  grep -Fxq "FOD_PG_PASSWORD='legacy-password'" "$TMP/$mode/.env"
  grep -q '^docker inspect .* legacy-pg$' "$CALL_LOG"
  grep -q '^docker exec -e ' "$CALL_LOG"
  if [[ "$mode" == combined ]]; then
    grep -Fq 'FOD_PROBE_HOST=pg.example.test' "$CALL_LOG"
  else
    if grep -Fq 'FOD_PROBE_HOST' "$CALL_LOG"; then exit 1; fi
  fi
  grep -lE "^WorkingDirectory=$TMP/$mode$" "$TMP/units/"* |
    xargs -r grep -q '^ExecStartPre=.*docker inspect .* legacy-pg '
done
echo 'PASS remote and legacy client installation regressions'
