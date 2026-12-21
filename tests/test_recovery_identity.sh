#!/bin/bash
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
source "$ROOT/installer/recovery-identity.sh" || exit 1
ID="$(printf '%064d' 1)"
OTHER="$(printf '%064d' 2)"
docker() {
  case "$*" in
    *'.Id'*) printf '%s\n' "${MOCK_ID:-$ID}" ;;
    *working_dir*) printf '%s\n' "${MOCK_IDENTITY:-/opt/demo|demo|fod|/mnt/demo}" ;;
    *Config.Env*) printf 'FOD_FUSE_FSNAME=%s\n' "${MOCK_FS:-fod:demo:0123456789abcdef}" ;;
    *RestartPolicy.Name*) printf '%s\n' "${MOCK_POLICY:-no}" ;;
    *) return 1 ;;
  esac
}
check() {
  local expected="$1" rc=0 output
  shift
  output="$(recovery_client_id fod-client-demo /opt/demo demo /mnt/demo fod:demo:0123456789abcdef "$@")" || rc=$?
  if [[ "$expected" == ok ]]; then
    [[ "$rc" == 0 && "$output" == "$ID" ]] || exit 1
  else
    [[ "$rc" == 1 && -z "$output" ]] || exit 1
  fi
}
check ok
check ok "$ID"
check fail "$OTHER"
MOCK_ID="$OTHER" check fail "$ID"
MOCK_ID=invalid check fail
MOCK_IDENTITY=foreign check fail
MOCK_FS=foreign check fail
MOCK_POLICY=always check fail
echo "OK recovery identity"
