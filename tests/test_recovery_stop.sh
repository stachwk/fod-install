#!/bin/bash
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
source "$ROOT/installer/recovery-stop.sh" || exit 1
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
ID="$(printf '%064d' 1)"
recovery_admin_cancel() { [[ "${CANCEL:-yes}" == yes ]]; }
recovery_client_id() { printf '%s\n' "${IDENTITY:-$ID}"; }
mount_state() { echo "${LAYER:-bind}"; }
recovery_bounded_command() {
  [[ "$3" == /usr/bin/docker ]] || return 1
  case "$4" in
    inspect)
      [[ "$6" == '{{.State.Status}}' && "$7" == "$ID" ]] || return 1
      if [[ -f "$TMP/stopped" ]]; then echo "${AFTER:-exited}"; else echo "${STATE:-running}"; fi ;;
    stop)
      [[ "$*" == "60 2 /usr/bin/docker stop --signal SIGTERM --timeout -1 $ID" ]] || return 1
      touch "$TMP/stopped"
      return "${STOP_RC:-0}" ;;
    *) return 1 ;;
  esac
}
check() {
  local expected="$1" stopped="$2" rc=0
  rm -f "$TMP/stopped"
  recovery_stop_checked "$TMP" "$ID" name target project path fs || rc=$?
  [[ "$rc" == "$expected" ]] || return 1
  if [[ "$stopped" == yes ]]; then [[ -f "$TMP/stopped" ]]; else [[ ! -e "$TMP/stopped" ]]; fi
}
check 0 yes || exit 1
STATE=exited check 0 no || exit 1
CANCEL=no check 1 no || exit 1
IDENTITY=foreign check 1 no || exit 1
STATE=dead check 1 no || exit 1
STOP_RC=124 check 1 yes || exit 1
AFTER=running check 1 yes || exit 1
LAYER=fuse check 1 yes || exit 1
echo "OK recovery checked stop"
