#!/bin/bash
# Testuj petle bez uruchamiania rzeczywistych kontenerow.
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
source "$ROOT/installer/recovery-policy.sh" || exit 1
source "$ROOT/installer/recovery-loop.sh" || exit 1
ID="$(printf '%064d' 1)"
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
docker() {
  [[ "$*" == "wait $ID" ]] || return 1
  printf '%s\n' "${MOCK_STATUS:-0}"
  return "${MOCK_RC:-0}"
}
[[ "$(recovery_wait_status "$ID")" == 0 ]] || exit 1
[[ "$(MOCK_STATUS=17 recovery_wait_status "$ID")" == 17 ]] || exit 1
for status in invalid 256 -1 00; do
  if MOCK_STATUS="$status" recovery_wait_status "$ID"; then exit 1; fi
done
if MOCK_RC=1 recovery_wait_status "$ID"; then exit 1; fi
if recovery_wait_status invalid; then exit 1; fi
rc=0
recovery_supervise "$ID" || rc=$?
[[ "$rc" == 2 ]] || exit 1
recovery_healthy_since() { :; }
recovery_monotonic_seconds() { echo 100; }
recovery_delay() { return "${MOCK_DELAY:-0}"; }
recovery_ready() { [[ "$1" == "$ID" && "${MOCK_READY:-yes}" == yes ]]; }
recovery_start() { [[ "$1" == "$ID" ]] || return 1; echo start >> "$TMP/starts"; }
rc=0
recovery_supervise "$ID" || rc=$?
[[ "$rc" == 1 && "$(wc -l < "$TMP/starts")" == 5 ]] || exit 1
rm "$TMP/starts" || exit 1
rc=0
MOCK_READY=no recovery_supervise "$ID" || rc=$?
[[ "$rc" == 1 && ! -e "$TMP/starts" ]] || exit 1
rc=0
MOCK_DELAY=130 recovery_supervise "$ID" || rc=$?
[[ "$rc" == 1 && ! -e "$TMP/starts" ]] || exit 1
echo "OK recovery loop"
