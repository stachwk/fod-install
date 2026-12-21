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
source "$ROOT/installer/recovery-health.sh" || exit 1
recovery_delay() { return "${MOCK_DELAY:-0}"; }
recovery_ready() { [[ "$1" == "$ID" && "${MOCK_READY:-yes}" == yes ]]; }
recovery_start() { [[ "$1" == "$ID" ]] || return 1; echo start >> "$TMP/starts"; }
recovery_health_sample() {
  local n=0
  [[ "$1" == "$ID" ]] || return 1
  if [[ -f "$TMP/starts" ]]; then n="$(wc -l < "$TMP/starts")"; fi
  printf 'exited|2026-12-21T12:00:0%sZ\n' "$n"
}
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
# Symuluj probki zdrowia i zegara; bez rzeczywistego oczekiwania.
recovery_health_sample() {
  local n
  n="$(cat "$TMP/sample")" || return 1
  echo "$((n+1))" >"$TMP/sample"
  if (( n == 0 )); then echo 'exited|2026-12-21T12:00:00Z'
  elif (( n <= 63 )); then echo 'healthy|2026-12-21T12:00:01Z'
  elif (( n == 64 )); then echo 'exited|2026-12-21T12:00:01Z'
  else return 1; fi
}
recovery_clock_sample() {
  local n
  n="$(cat "$TMP/sample")" || return 1
  printf '%s %s\n' "$((n*5000))" "$((n*5000))"
}
# Sprawdz reset budzetu przez obserwacje argumentu polityki.
recovery_next_attempt() {
  echo "$1" >>"$TMP/budget"
  echo "$(($1+1))"
}
echo 0 >"$TMP/sample"
rc=0
recovery_supervise "$ID" || rc=$?
[[ "$rc" == 1 && "$(cat "$TMP/budget")" == $'0\n0' ]] || exit 1
echo "OK recovery loop"

# Przerwij stabilnosc tuz przed odnowieniem budzetu.
recovery_health_sample() {
  local n
  n="$(cat "$TMP/sample")" || return 1
  echo "$((n+1))" >"$TMP/sample"
  if (( n == 0 )); then echo 'exited|2026-12-21T12:00:00Z'
  elif (( n == 64 )); then echo 'exited|2026-12-21T12:00:01Z'
  elif (( n > 64 )); then return 1
  elif [[ "$MODE" == foreign && "$n" == 3 ]]; then echo 'healthy|2026-12-21T12:00:02Z'
  elif [[ "$MODE" == unhealthy && "$n" == 60 ]]; then echo 'unhealthy|2026-12-21T12:00:01Z'
  else echo 'healthy|2026-12-21T12:00:01Z'; fi
}
recovery_clock_sample() {
  local n offset=0
  n="$(cat "$TMP/sample")" || return 1
  if [[ "$MODE" == suspend ]] && (( n >= 61 )); then offset=3600000; fi
  printf '%s %s\n' "$((n*5000))" "$((n*5000+offset))"
}
for MODE in suspend unhealthy foreign; do
  echo 0 >"$TMP/sample"
  : >"$TMP/budget"
  : >"$TMP/starts"
  rc=0
  recovery_supervise "$ID" || rc=$?
  [[ "$rc" == 1 ]] || exit 1
  if [[ "$MODE" == foreign ]]; then
    [[ "$(cat "$TMP/budget")" == 0 && "$(wc -l <"$TMP/starts")" == 1 ]] || exit 1
  else
    [[ "$(cat "$TMP/budget")" == $'0\n1' && "$(wc -l <"$TMP/starts")" == 2 ]] || exit 1
  fi
done
# Blad startu nie moze prowadzic do kolejnej proby.
recovery_start() { echo start >>"$TMP/starts"; return 1; }
echo 0 >"$TMP/sample"
: >"$TMP/starts"
: >"$TMP/budget"
rc=0
recovery_supervise "$ID" || rc=$?
[[ "$rc" == 1 && "$(wc -l <"$TMP/starts")" == 1 && "$(cat "$TMP/budget")" == 0 ]] || exit 1
echo "OK recovery loop fault cases"
