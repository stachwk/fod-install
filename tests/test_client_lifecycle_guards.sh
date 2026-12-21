#!/usr/bin/env bash
# Testuj rzeczywiste funkcje instalatora bez zmian w systemie.
set -u
set -o pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
fail() { echo "ERROR: $*" >&2; exit 2; }
# Wyodrebnij funkcje, nie uruchamiaj calego instalatora.
for fn in verify_client_stopped prepare_supervisor_directories; do
  awk -v fn="$fn" '$0 == fn "() {" {p=1} p {print} p && /^}$/ {exit}' "$ROOT/fod.install" > "$TMP/$fn.sh"
  grep -Fxq "$fn() {" "$TMP/$fn.sh" || exit 1
  source "$TMP/$fn.sh"
done
id=test
docker() { [[ "$MOCK_STATE" != error ]] || return 1; printf '%s\n' "$MOCK_STATE"; }
mount_state() { [[ "$MOCK_LAYER" != error ]] || return 1; printf '%s\n' "$MOCK_LAYER"; }
check() {
  local expected="$1" rc=0
  shift
  ( "$@" ) > "$TMP/output" 2>&1 || rc=$?
  [[ "$rc" == "$expected" ]] || { cat "$TMP/output"; echo "FAIL: expected=$expected actual=$rc"; exit 1; }
}
MOCK_STATE=exited MOCK_LAYER=bind check 0 verify_client_stopped
MOCK_STATE=running MOCK_LAYER=bind check 2 verify_client_stopped
MOCK_STATE=error MOCK_LAYER=bind check 2 verify_client_stopped
MOCK_STATE=exited MOCK_LAYER=fuse check 2 verify_client_stopped
MOCK_STATE=exited MOCK_LAYER=ambiguous check 2 verify_client_stopped
MOCK_STATE=exited MOCK_LAYER=absent check 2 verify_client_stopped
MOCK_STATE=exited MOCK_LAYER=error check 2 verify_client_stopped
# Zmien tylko liste katalogow w kopii funkcji, aby test nie dotykal /usr.
sed 's@for directory in / /usr /usr/local /usr/local/libexec /usr/local/libexec/fod; do@for directory in "$TEST_DIR"; do@' "$TMP/prepare_supervisor_directories.sh" > "$TMP/isolated.sh"
grep -Fq 'for directory in "$TEST_DIR"; do' "$TMP/isolated.sh" || exit 1
source "$TMP/isolated.sh"
TEST_DIR="$TMP/dir"
check 2 prepare_supervisor_directories no
[[ ! -e "$TEST_DIR" ]] || exit 1
mkdir "$TEST_DIR" || exit 1
# Symuluj wlasciciela root, pozostaw rzeczywiste sprawdzanie trybu.
stat() { if [[ "$*" == "-c %u "* ]]; then echo "${MOCK_UID:-0}"; else command stat "$@"; fi; }
chmod 755 "$TEST_DIR" || exit 1
check 0 prepare_supervisor_directories no
MOCK_UID=1000 check 2 prepare_supervisor_directories no
chmod 775 "$TEST_DIR" || exit 1
check 2 prepare_supervisor_directories no
chmod 757 "$TEST_DIR" || exit 1
check 2 prepare_supervisor_directories no
rmdir "$TEST_DIR" || exit 1
ln -s "$TMP" "$TEST_DIR" || exit 1
check 2 prepare_supervisor_directories no
check 2 prepare_supervisor_directories yes
echo "OK client lifecycle guards"
