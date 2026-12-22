#!/bin/bash
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)" || exit 1
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
cat > "$TMP/docker" <<'MOCK'
#!/bin/bash
case "$*" in
  *'.Id'*) printf '%064d\n' 1 ;;
  *working_dir*) echo "${MOCK_IDENTITY:-/opt/demo|demo|fod|/mnt/demo}" ;;
  *Config.Env*) echo "FOD_FUSE_FSNAME=${MOCK_FS:-fod:demo:0123456789abcdef}" ;;
  *RestartPolicy.Name*) echo "${MOCK_POLICY:-no}" ;;
  wait\ *)
    [[ "$2" == "$(printf '%064d' 1)" ]] || exit 99
    touch "$WAIT_LOG"
    echo "${MOCK_STATUS:-0}"
    exit "${MOCK_CLI_RC:-0}" ;;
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
  [[ "$rc" == "$expected" ]] || { echo "FAIL: $* expected=$expected actual=$rc" >&2; exit 1; }
}
run 0
[[ -f "$WAIT_LOG" ]] || exit 1
run 17 MOCK_STATUS=17
[[ -f "$WAIT_LOG" ]] || exit 1
run 1 MOCK_STATUS=invalid
run 1 MOCK_STATUS=256
run 1 MOCK_CLI_RC=1
run 1 MOCK_IDENTITY=foreign
[[ ! -e "$WAIT_LOG" ]] || exit 1
run 1 MOCK_FS=foreign
[[ ! -e "$WAIT_LOG" ]] || exit 1
run 1 MOCK_POLICY=always
[[ ! -e "$WAIT_LOG" ]] || exit 1
echo "OK client-wait"
