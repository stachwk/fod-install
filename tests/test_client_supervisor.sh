#!/bin/bash
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
[[ "$EUID" == 0 ]] || { echo "SKIP supervisor integration requires root"; exit 0; }
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
export TEST_DIR="$TMP"
mkdir -m 700 "$TMP/runtime" || exit 1
(umask 077; touch "$TMP/runtime/lifecycle.lock") || exit 1
cp "$ROOT/installer/client-supervisor.sh" "$TMP/" || exit 1
# Zastepuj tylko granice operacji zewnetrznych; zachowaj petle i blokade.
for module in admin loop policy health start stop guards identity postgres; do
  cp "$ROOT/installer/recovery-$module.sh" "$TMP/" || exit 1
done
cat >"$TMP/recovery-identity.sh" <<'MOCK'
recovery_client_id() {
  [[ "${FOREIGN:-0}" == 0 ]] || return 1
  printf '%s\n' "$6"
}
MOCK
cat >"$TMP/recovery-postgres.sh" <<'MOCK'
recovery_bounded_command() {
  [[ "$3" == /usr/bin/docker ]] || return 1
  case "$4" in
    inspect)
      # Health inspect zawiera dodatkowe argumenty --type container.
      local format
      if [[ "$5" == --type && "$6" == container && "$7" == -f ]]; then
        format="$8"
      elif [[ "$5" == -f ]]; then
        format="$6"
      else
        return 1
      fi
      case "$format" in
        *Mounts*) echo "$TEST_DIR/fod-mount-session.lock" ;;
        *RestartPolicy*) echo no ;;
        *StartedAt*)
          if [[ -f "$TEST_DIR/started" ]]; then
            echo "$TEST_ID|running|healthy|2026-12-21T12:00:01Z"
          else
            echo "$TEST_ID|exited|none|2026-12-21T12:00:00Z"
          fi ;;
        '{{.State.Status}}')
          if [[ -f "$TEST_DIR/started" ]]; then echo running; elif [[ -f "$TEST_DIR/created" ]]; then echo created; else echo exited; fi ;;
        *) return 1 ;;
      esac ;;
    start) [[ "$5" == "$TEST_ID" ]] || return 1; rm -f "$TEST_DIR/created"; touch "$TEST_DIR/started" ;;
    stop) [[ "${@: -1}" == "$TEST_ID" ]] || return 1; rm -f "$TEST_DIR/started" ;;
    *) return 1 ;;
  esac
}
recovery_postgres_docker_ready() { [[ "${SQL_FAIL:-0}" == 0 ]]; }
MOCK
# Zachowaj rzeczywiste kontrole sesji, podstaw tylko stan montowania.
cat >>"$TMP/recovery-guards.sh" <<'MOCK'

mount_state() {
  if [[ -f "$TEST_DIR/started" ]]; then echo fuse; else echo bind; fi
}
MOCK
# Zakoncz petle po pierwszym potwierdzonym starcie, bez dlugiego sleep.
cat >>"$TMP/recovery-policy.sh" <<'MOCK'

recovery_delay() { [[ ! -f "$TEST_DIR/started" ]]; }
MOCK
export TEST_ID="$(printf '%064d' 1)"
mkdir "$TMP/mount" || exit 1
touch "$TMP/fod-mount-session.lock" || exit 1
run() {
  bash "$TMP/client-supervisor.sh" "$1" "$TMP/runtime" "$TEST_ID" name "$TMP" project "$TMP/mount" fs fod 3.5.28
}
# Oczekiwany blad petli po kontrolowanym zakonczeniu testu.
rc=0
run supervise || rc=$?
[[ "$rc" == 2 && -f "$TMP/started" ]] || { echo "FAIL supervisor recovery: rc=$rc, start not confirmed" >&2; exit 1; }
run stop || exit 1
[[ ! -e "$TMP/started" && -d "$TMP/runtime/stopping" ]] || exit 1
if run supervise; then exit 1; fi
[[ ! -e "$TMP/started" ]] || exit 1
rmdir "$TMP/runtime/stopping" || exit 1
if SQL_FAIL=1 run supervise; then exit 1; fi
[[ ! -e "$TMP/started" ]] || exit 1
if FOREIGN=1 run supervise; then exit 1; fi
[[ ! -e "$TMP/started" ]] || exit 1
echo "OK client supervisor integration"

# Pierwszy start: stan created nie jest dozwolony w automatycznym recovery.
touch "$TMP/created" || exit 1
if run supervise; then exit 1; fi
[[ -f "$TMP/created" && ! -e "$TMP/started" ]] || exit 1
run stop || exit 1
[[ -d "$TMP/runtime/stopping" && -f "$TMP/created" ]] || exit 1
if SQL_FAIL=1 run begin; then exit 1; fi
[[ -d "$TMP/runtime/stopping" && -f "$TMP/created" && ! -e "$TMP/started" ]] || exit 1
run begin || exit 1
[[ ! -e "$TMP/runtime/stopping" && ! -e "$TMP/created" && -f "$TMP/started" ]] || exit 1
run stop || exit 1
[[ -d "$TMP/runtime/stopping" && ! -e "$TMP/started" ]] || exit 1
echo "OK client supervisor initial activation"
