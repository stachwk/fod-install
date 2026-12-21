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
