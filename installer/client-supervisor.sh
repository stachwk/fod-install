#!/bin/bash
# Punkt wejscia supervisora; instalacja systemd musi dostarczyc chroniony runtime.
set -u
set -o pipefail
# Nie dziedzicz zgody na stan created z otoczenia.
unset recovery_allow_created
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
fail() { printf 'FOD supervisor: %s\n' "$*" >&2; exit 2; }
info() { printf 'FOD supervisor: %s\n' "$*"; }
[[ $# == 10 ]] || fail "Expected action runtime ID name target project mount fs schema version"
action="$1" runtime="$2" expected="$3" name="$4" TARGET="$5" project="$6" path="$7" fs="$8" schema="$9" version="${10}"
[[ "$EUID" == 0 ]] || fail "Root required"
[[ "$action" == supervise || "$action" == stop || "$action" == begin ]] || fail "Invalid action"
[[ "$expected" =~ ^[a-f0-9]{64}$ ]] || fail "Invalid container ID"
[[ "$TARGET" == /* && "$path" == /* && "$runtime" == /* ]] || fail "Invalid paths"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$schema" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]] || fail "Invalid schema or version"
DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)" || exit 2
for module in guards identity postgres health policy loop start admin stop; do
  source "$DIR/recovery-$module.sh" || fail "Cannot load recovery-$module"
done
# Ogranicz czas kazdego wywolania Docker w starszych funkcjach kontroli.
docker() { recovery_bounded_command 10 2 /usr/bin/docker "$@"; }
verify_client_identity() {
  id="$(recovery_client_id "$name" "$TARGET" "$project" "$path" "$fs" "$expected")" || fail "Client identity mismatch"
}
verify_client_identity
if [[ "$action" == stop ]]; then
  recovery_stop_checked "$runtime" "$expected" "$name" "$TARGET" "$project" "$path" "$fs" || fail "Shutdown not confirmed"
  exit 0
fi
# Nie tworz ani nie kasuj markera STOP w supervisorze.
[[ -d "$runtime" && ! -L "$runtime" && "$(stat -c '%u:%a' "$runtime")" == 0:700 ]] || fail "Invalid runtime"
[[ -f "$runtime/lifecycle.lock" && ! -L "$runtime/lifecycle.lock" ]] || fail "Missing lifecycle lock"
lock="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/run/fod/mount-session.lock"}}{{.Source}}{{end}}{{end}}' "$expected")" || fail "Cannot inspect session lock"
if [[ "$action" == begin ]]; then
  recovery_admin_begin "$runtime" "$expected" "$lock" "$schema" "$version" || fail "Explicit activation failed"
  exit 0
fi
[[ ! -e "$runtime/stopping" && ! -L "$runtime/stopping" ]] || fail "Administrative stop requested"
recovery_ready() {
  [[ ! -e "$runtime/stopping" && ! -L "$runtime/stopping" ]] || return 1
  [[ "$1" == "$expected" ]] || return 1
}
recovery_start() {
  recovery_admin_start "$runtime" "$1" "$lock" "$schema" "$version"
}
recovery_supervise "$expected" || fail "Recovery ended without confirmation; administrative intervention required"
