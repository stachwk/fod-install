#!/bin/bash
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)" || exit 1
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
cat > "$TMP/docker" <<'MOCK'
#!/bin/bash
case "$*" in
  *'.Id'*) printf '%064d\n' 1 ;;
  *working_dir*) echo "${identity:-/opt/demo|demo|fod|/mnt/demo}" ;;
  *Config.Env*) echo "FOD_FUSE_FSNAME=${fs:-fod:demo:0123456789abcdef}" ;;
  *RestartPolicy.Name*) echo "${policy:-no}" ;;
  wait\ *)
    [[ "$2" == "$(printf '%064d' 1)" ]] || exit 99
    touch "$WAIT_LOG"
    echo "${status:-0}"
    exit "${cli_rc:-0}" ;;
  *) exit 99 ;;
esac
MOCK
chmod +x "$TMP/docker" || exit 1
export PATH="$TMP:$PATH" WAIT_LOG="$TMP/wait"
run() {
  local expected=$1 rc=0
  shift
  rm -f "$WAIT_LOG"
  env "$@" bash "$ROOT/installer/client-wait.sh" fod-client-demo /opt/demo demo /mnt/demo fod:demo:0123456789abcdef || rc=$?
  [[ "$rc" == "$expected" ]] || exit 1
}
run 0
[[ -f "$WAIT_LOG" ]] || exit 1
run 17 status=17
[[ -f "$WAIT_LOG" ]] || exit 1
run 1 status=invalid
run 1 status=256
run 1 cli_rc=1
run 1 identity=foreign
[[ ! -e "$WAIT_LOG" ]] || exit 1
run 1 fs=foreign
[[ ! -e "$WAIT_LOG" ]] || exit 1
run 1 policy=always
[[ ! -e "$WAIT_LOG" ]] || exit 1
echo "OK client-wait"
