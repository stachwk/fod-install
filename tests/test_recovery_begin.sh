#!/bin/bash
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
[[ "$EUID" == 0 ]] || { echo "SKIP explicit start requires root"; exit 0; }
source "$ROOT/installer/recovery-admin.sh" || exit 1
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
(umask 077; touch "$TMP/lifecycle.lock") || exit 1
mkdir "$TMP/stopping" || exit 1
verify_client_recovery_ready() { [[ "${READY:-yes}" == yes ]]; }
recovery_start_checked() { echo start >>"$TMP/log"; [[ "${START:-yes}" == yes ]]; }
begin() { recovery_admin_begin "$TMP" id lock fod 3.5.28; }
if READY=no begin; then exit 1; fi
[[ -d "$TMP/stopping" && ! -e "$TMP/log" ]] || exit 1
(
  exec 8<"$TMP/lifecycle.lock" || exit 1
  flock -n 8 || exit 1
  if begin; then exit 1; fi
) || exit 1
[[ -d "$TMP/stopping" && ! -e "$TMP/log" ]] || exit 1
if START=no begin; then exit 1; fi
[[ -d "$TMP/stopping" ]] || exit 1
begin || exit 1
[[ ! -e "$TMP/stopping" && "$(wc -l <"$TMP/log")" == 2 ]] || exit 1
echo "OK recovery explicit start"
