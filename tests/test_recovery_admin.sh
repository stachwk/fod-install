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

# Ogranicz oczekiwanie testu na sygnal od procesu potomnego.
await_file() {
  local i
  for ((i=0;i<200;i++)); do
    [[ -e "$1" ]] && return 0
    sleep 0.05
  done
  return 1
}
# Dwa niezalezne katalogi odpowiadaja dwom klientom.
mkdir -m 700 "$TMP/other" || exit 1
touch "$TMP/other/lifecycle.lock" || exit 1
for PHASE in sql docker; do
  rm -f "$TMP/entered" "$TMP/release" "$TMP/cancelled" || exit 1
  recovery_start_checked() {
    touch "$TMP/entered" || return 1
    await_file "$TMP/release" || return 1
    echo "$PHASE" >>"$TMP/log"
  }
  start &
  starter=$!
  await_file "$TMP/entered" || exit 1
  # Drugi start tego samego klienta musi zostac odrzucony.
  if start; then exit 1; fi
  (
    recovery_admin_cancel "$TMP" || exit 1
    touch "$TMP/cancelled"
  ) &
  stopper=$!
  await_file "$TMP/stopping" || exit 1
  [[ ! -e "$TMP/cancelled" ]] || exit 1
  # Inny klient nie moze byc blokowany przez ten sam STOP.
  (
    recovery_start_checked() { :; }
    recovery_admin_start "$TMP/other" id lock fod 3.5.28
  ) || exit 1
  touch "$TMP/release" || exit 1
  wait "$starter" || exit 1
  wait "$stopper" || exit 1
  [[ -f "$TMP/cancelled" ]] || exit 1
  if start; then exit 1; fi
  recovery_admin_cancel "$TMP" || exit 1
  rmdir "$TMP/stopping" || exit 1
done
# Symuluj timeout flock bez czekania 120 sekund.
(
  flock() {
    [[ "$*" == "-w 120 7" ]] || return 2
    return 1
  }
  if recovery_admin_cancel "$TMP"; then exit 1; fi
  [[ -d "$TMP/stopping" ]]
) || exit 1
if start; then exit 1; fi
echo "OK recovery administrative concurrency"
