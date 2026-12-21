#!/usr/bin/env bash
# Sprawdz granice budzetu bez oczekiwania i uruchamiania kontenerow.
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
source "$ROOT/installer/recovery-policy.sh" || exit 1
check() {
  local expected="$1" expected_rc="$2" output rc=0
  shift 2
  output="$(recovery_next_attempt "$@")" || rc=$?
  [[ "$output" == "$expected" && "$rc" == "$expected_rc" ]] ||
    { echo "FAIL: $* output=$output rc=$rc"; exit 1; }
}
for n in 0 1 2 3 4; do
  check "$((n+1))" 0 "$n" 0
done
check "" 1 5 0
check "" 1 5 299
check 1 0 5 300
check 1 0 5 301
check 1 0 3 300
check "" 2 6 0
check "" 2 -1 0
check "" 2 0 -1
check "" 2 0 08
check "" 2 x 0
echo "OK recovery policy"
