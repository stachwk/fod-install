#!/bin/bash
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
[[ "$EUID" == 0 ]] || { echo "SKIP bundle requires root"; exit 0; }
source "$ROOT/installer/recovery-bundle.sh" || exit 1
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
mkdir -m 755 "$TMP/lib" || exit 1
bundle() { recovery_bundle "$ROOT/installer" "$TMP/lib" "$1"; }
if bundle verify; then exit 1; fi
bundle install || exit 1
bundle verify || exit 1
bundle install || exit 1
DEST="$TMP/lib/client-supervisor-v1"
chmod 666 "$DEST/recovery-admin.sh" || exit 1
if bundle verify; then exit 1; fi
if bundle install; then exit 1; fi
chmod 644 "$DEST/recovery-admin.sh" || exit 1
echo '# changed' >>"$DEST/recovery-admin.sh"
if bundle install; then exit 1; fi
grep -Fxq '# changed' "$DEST/recovery-admin.sh" || exit 1
rm -rf "$DEST" || exit 1
ln -s "$TMP" "$DEST" || exit 1
if bundle install; then exit 1; fi
echo "OK recovery protected bundle"
