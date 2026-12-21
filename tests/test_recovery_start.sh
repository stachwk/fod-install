#!/bin/bash
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
source "$ROOT/installer/recovery-start.sh" || exit 1
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
ID="$(printf '%064d' 1)"
verify_client_recovery_ready() {
  [[ "$1" == /test/lock && "$2" == "$ID" ]] || return 1
  echo guard >>"$TMP/log"
  [[ "${FAIL_GUARD:-0}" == 0 ]] || return 1
  if [[ "${FAIL_SECOND:-0}" == 1 && -f "$TMP/sql" ]]; then return 1; fi
}
recovery_postgres_docker_ready() {
  [[ "$1" == "$ID" && "$2" == fod && "$3" == 3.5.28 ]] || return 1
  echo sql >>"$TMP/log"
  touch "$TMP/sql"
  [[ "${FAIL_SQL:-0}" == 0 ]]
}
recovery_bounded_command() {
  shift 2
  [[ "$1" == /usr/bin/docker ]] || return 1
  case "$2" in
    start)
      [[ "$3" == "$ID" ]] || return 1
      echo start >>"$TMP/log"
      return "${START_RC:-0}" ;;
    inspect)
      [[ "$5" == "$ID" ]] || return 1
      echo inspect >>"$TMP/log"
      printf '%s\n' "${STATE:-running}" ;;
    *) return 1 ;;
  esac
}
run_case() {
  local expected="$1" rc=0
  shift
  : >"$TMP/log"
  rm -f "$TMP/sql"
  recovery_start_checked "$ID" /test/lock fod 3.5.28 || rc=$?
  [[ "$rc" == "$expected" ]] || return 1
  [[ "$(cat "$TMP/log")" == "$(printf '%s\n' "$@")" ]]
}
run_case 0 guard sql guard start inspect || exit 1
FAIL_GUARD=1 run_case 1 guard || exit 1
FAIL_SQL=1 run_case 1 guard sql || exit 1
FAIL_SECOND=1 run_case 1 guard sql guard || exit 1
START_RC=124 run_case 1 guard sql guard start inspect || exit 1
STATE=exited run_case 1 guard sql guard start inspect || exit 1
echo "OK recovery checked start"
