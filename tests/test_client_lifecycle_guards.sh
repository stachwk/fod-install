#!/usr/bin/env bash
# Testuj rzeczywiste funkcje instalatora bez zmian w systemie.
set -u
set -o pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
fail() { echo "ERROR: $*" >&2; exit 2; }
# Wyodrebnij funkcje, nie uruchamiaj calego instalatora.
for fn in verify_client_stopped verify_client_unit_stopped prepare_supervisor_directories; do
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
# Testuj preflight na rzeczywistym pliku blokady i pustym katalogu.
awk '/^verify_client_recovery_ready\(\) \($/{p=1} p{print} p && /^\)$/{exit}' "$ROOT/fod.install" > "$TMP/recovery.sh"
grep -Fxq 'verify_client_recovery_ready() (' "$TMP/recovery.sh" || exit 1
source "$TMP/recovery.sh"
TARGET="$TMP/target"
path="$TMP/mount"
mkdir "$TARGET" "$path" || exit 1
lock="$TARGET/fod-mount-session.lock"
touch "$lock" || exit 1
RECOVERY_ID="$(printf '%064d' 1)"
verify_client_identity() { [[ "${MOCK_IDENTITY:-ok}" == ok ]] || fail "Foreign container"; id="${MOCK_ID:-$RECOVERY_ID}"; }
docker() {
  case "$*" in
    *State.Status*) printf '%s\n' "${MOCK_STATE:-exited}" ;;
    *RestartPolicy.Name*) printf '%s\n' "${MOCK_POLICY:-no}" ;;
    *mount-session.lock*) printf '%s\n' "${MOCK_LOCK:-$lock}" ;;
    *) return 1 ;;
  esac
}
mount_state() { printf '%s\n' "${MOCK_LAYER:-bind}"; }
info() { echo "INFO: $*"; }
check 0 verify_client_recovery_ready "$lock" "$RECOVERY_ID"
MOCK_IDENTITY=foreign check 2 verify_client_recovery_ready "$lock" "$RECOVERY_ID"
MOCK_ID="$(printf '%064d' 2)" check 2 verify_client_recovery_ready "$lock" "$RECOVERY_ID"
check 2 verify_client_recovery_ready "$lock" invalid
MOCK_STATE=running check 2 verify_client_recovery_ready "$lock" "$RECOVERY_ID"
MOCK_LAYER=fuse check 2 verify_client_recovery_ready "$lock" "$RECOVERY_ID"
MOCK_POLICY=always check 2 verify_client_recovery_ready "$lock" "$RECOVERY_ID"
MOCK_LOCK="$TMP/foreign.lock" check 2 verify_client_recovery_ready "$lock" "$RECOVERY_ID"
check 2 verify_client_recovery_ready "$TMP/foreign.lock" "$RECOVERY_ID"
# Zajeta blokada musi zatrzymac odzyskiwanie.
(
  exec 7<"$lock" || exit 1
  flock -n 7 || exit 1
  check 2 verify_client_recovery_ready "$lock" "$RECOVERY_ID"
) || exit 1
check 0 verify_client_recovery_ready "$lock" "$RECOVERY_ID"
touch "$path/local-data" || exit 1
check 2 verify_client_recovery_ready "$lock" "$RECOVERY_ID"
[[ -f "$path/local-data" ]] || exit 1
rm "$path/local-data" "$lock" || exit 1
check 2 verify_client_recovery_ready "$lock" "$RECOVERY_ID"
touch "$TMP/other-lock" || exit 1
ln -s "$TMP/other-lock" "$lock" || exit 1
check 2 verify_client_recovery_ready "$lock" "$RECOVERY_ID"
echo "OK client recovery preflight"
# Stan jednostki musi byc jednoznaczny, niezaleznie od stanu kontenera.
client_unit=test.service
systemctl() {
  [[ "${MOCK_UNIT:-inactive}" != error ]] || return 1
  printf '%s\n' "${MOCK_UNIT:-inactive}"
}
check 0 verify_client_unit_stopped
MOCK_UNIT=failed check 0 verify_client_unit_stopped
for state in active activating deactivating reloading error; do
  MOCK_UNIT="$state" check 2 verify_client_unit_stopped
done
MOCK_STATE=running check 2 verify_client_unit_stopped
MOCK_LAYER=fuse check 2 verify_client_unit_stopped
echo "OK client unit shutdown guard"
echo "OK client lifecycle guards"
