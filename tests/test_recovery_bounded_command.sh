#!/bin/bash
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
source "$ROOT/installer/recovery-postgres.sh" || exit 1
# Testuj rzeczywiste procesy, bez bazy i bez narzedzia timeout.
expect_rc() {
  local expected="$1" rc
  shift
  recovery_bounded_command "$@"
  rc=$?
  [[ "$rc" == "$expected" ]] || {
    echo "FAIL: rc=$rc expected=$expected" >&2
    return 1
  }
}
expect_rc 0 2 1 /usr/bin/true || exit 1
expect_rc 17 2 1 /bin/bash -c 'exit 17' || exit 1
expect_rc 124 0.5 0.5 /usr/bin/sleep 10 || exit 1
expect_rc 124 0.5 0.5 /usr/bin/python3 -c 'import signal,time; signal.signal(signal.SIGTERM,signal.SIG_IGN); time.sleep(10)' || exit 1
expect_rc 125 0 1 /usr/bin/true || exit 1
expect_rc 125 1 1 /nonexistent-fod-test-command || exit 1
echo "OK recovery bounded command"
