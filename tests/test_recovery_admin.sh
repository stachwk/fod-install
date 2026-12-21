#!/bin/bash
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
source "$ROOT/installer/recovery-admin.sh" || exit 1
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
chmod 700 "$TMP" || exit 1
touch "$TMP/lifecycle.lock" || exit 1
recovery_start_checked() { echo start >>"$TMP/log"; }
start() { recovery_admin_start "$TMP" id lock fod 3.5.28; }
start || exit 1
[[ "$(cat "$TMP/log")" == start ]] || exit 1
# Blokada zajeta przez inna operacje nie pozwala rozpoczac startu.
(
  exec 8<"$TMP/lifecycle.lock" || exit 1
  flock -n 8 || exit 1
  if start; then exit 1; fi
) || exit 1
recovery_admin_cancel "$TMP" || exit 1
recovery_admin_cancel "$TMP" || exit 1
if start; then exit 1; fi
[[ "$(cat "$TMP/log")" == start ]] || exit 1
rmdir "$TMP/stopping" || exit 1
start || exit 1
[[ "$(wc -l <"$TMP/log")" == 2 ]] || exit 1
echo "OK recovery administrative gate"
