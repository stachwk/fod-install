#!/bin/bash
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
source "$ROOT/installer/recovery-health.sh" || exit 1
check() {
  local expected="$1"
  shift
  [[ "$(recovery_stable_step "$@")" == "$expected" ]]
}
check 5000 1000 2000 6000 7000 0 1 || exit 1
check 300000 1000 2000 6000 7000 298000 1 || exit 1
check 0 1000 2000 6000 7000 298000 0 || exit 1
check 0 1000 2000 6000 3607000 298000 1 || exit 1
check 0 1000 2000 11001 12001 298000 1 || exit 1
check 0 1000 2000 999 1999 298000 1 || exit 1
check 5000 1000 2000 6000 7100 0 1 || exit 1
check 0 1000 2000 6000 7101 0 1 || exit 1
if recovery_stable_step invalid 2000 6000 7000 0 1; then exit 1; fi
if recovery_stable_step 1000 2000 6000 7000 300001 1; then exit 1; fi
sample="$(recovery_clock_sample)" || exit 1
[[ "$sample" =~ ^[0-9]+\ [0-9]+$ ]] || exit 1
echo "OK recovery stability clocks"

# Symuluj probki Docker i stan montowania bez uruchamiania klienta.
ID="$(printf '%064d' 1)"
START=2026-12-21T12:00:00.123Z
recovery_bounded_command() {
  [[ "$3" == /usr/bin/docker && "$4" == inspect && "$9" == "$ID" ]] || return 1
  [[ "${MOCK_RC:-0}" == 0 ]] || return 1
  printf '%s|%s|%s|%s\n' "${MOCK_ID:-$ID}" "${MOCK_STATE:-running}" "${MOCK_HEALTH:-healthy}" "${MOCK_START:-$START}"
}
mount_state() { printf '%s\n' "${MOCK_MOUNT:-fuse}"; }
check_sample() {
  [[ "$(recovery_health_sample "$ID")" == "$1|$START" ]]
}
check_sample healthy || exit 1
MOCK_MOUNT=bind check_sample unhealthy || exit 1
MOCK_HEALTH=starting check_sample unhealthy || exit 1
MOCK_HEALTH=unhealthy check_sample unhealthy || exit 1
MOCK_HEALTH=none check_sample unhealthy || exit 1
MOCK_STATE=exited check_sample exited || exit 1
reject_sample() {
  if recovery_health_sample "$ID"; then return 1; fi
}
MOCK_RC=124 reject_sample || exit 1
MOCK_ID=foreign reject_sample || exit 1
MOCK_STATE=dead reject_sample || exit 1
MOCK_MOUNT=ambiguous reject_sample || exit 1
MOCK_START=invalid reject_sample || exit 1
echo "OK recovery health samples"
