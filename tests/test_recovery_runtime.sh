#!/bin/bash
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
[[ "$EUID" == 0 ]] || { echo "SKIP runtime requires root"; exit 0; }
source "$ROOT/installer/recovery-runtime.sh" || exit 1
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
mkdir -m 755 "$TMP/run" || exit 1
KEY=0123456789abcdef
prepare() { recovery_runtime_prepare "$TMP/run" "$KEY"; }
R="$(prepare)" || exit 1
[[ "$R" == "$TMP/run/$KEY" ]] || exit 1
inode="$(stat -c '%i' "$R/lifecycle.lock")" || exit 1
mkdir "$R/stopping" || exit 1
(
  exec 8<"$R/lifecycle.lock" || exit 1
  flock -n 8 || exit 1
  prepare >/dev/null || exit 1
  [[ "$(stat -c '%i' "$R/lifecycle.lock")" == "$inode" && -d "$R/stopping" ]] || exit 1
  if flock -n "$R/lifecycle.lock" true; then exit 1; fi
) || exit 1
KEY=fedcba9876543210 prepare >/dev/null || exit 1
[[ ! -e "$TMP/run/fedcba9876543210/stopping" ]] || exit 1
chmod 644 "$R/lifecycle.lock" || exit 1
if prepare; then exit 1; fi
chmod 600 "$R/lifecycle.lock" || exit 1
rm "$R/lifecycle.lock" || exit 1
ln -s /dev/null "$R/lifecycle.lock" || exit 1
if prepare; then exit 1; fi
if KEY=../escape prepare; then exit 1; fi
echo "OK recovery runtime preparation"
