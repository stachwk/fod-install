#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/fod-installer-independent.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
BIN="$TMP/bin"
mkdir -p "$BIN"
LOG="$TMP/calls"
: >"$LOG"

cat >"$BIN/docker" <<'MOCK'
#!/usr/bin/env bash
printf 'docker %s\n' "$*" >>"$CALL_LOG"
exit 90
MOCK
cat >"$BIN/psql" <<'MOCK'
#!/usr/bin/env bash
printf 'psql %s\n' "$*" >>"$CALL_LOG"
[[ "${PSQL_MODE:-ok}" == ok ]] || exit 1
case "$*" in
  *"pg_database"*) printf 'EXISTS\n' ;;
  *"schema_version"*) printf '44|3.5.22|false\n' ;;
  *) exit 1 ;;
esac
MOCK
cat >"$BIN/findmnt" <<'MOCK'
#!/usr/bin/env bash
printf 'findmnt %s\n' "$*" >>"$CALL_LOG"
if [[ "$*" == *'-o TARGET,SOURCE,FSTYPE'* ]]; then
  printf '/tmp/active-fod fod:demo fuse.fod\n'
fi
MOCK
for tool in git cargo; do
  cat >"$BIN/$tool" <<'MOCK'
#!/usr/bin/env bash
printf '%s %s\n' "${0##*/}" "$*" >>"$CALL_LOG"
exit 90
MOCK
done
for tool in docker psql findmnt git cargo; do chmod +x "$BIN/$tool"; done
export CALL_LOG="$LOG"

# Default Docker plan needs only bundled files and does not probe the host DB,
# even when Docker is present. It also works without Git and Cargo.
output="$(PATH="$BIN:$PATH" "$ROOT/fod.install" --target "$TMP/new-target" --mount-dir "$TMP/new-mount")"
grep -Fq 'TEMPLATE: PASS' <<<"$output"
grep -Fq 'DRY RUN:' <<<"$output"
grep -Fq 'mode=readwrite' <<<"$output"
grep -Fq 'allow_other=false' <<<"$output"
readonly_output="$(PATH="$BIN:$PATH" "$ROOT/fod.install" install client --mode readonly --target "$TMP/readonly-target" --mount-dir "$TMP/readonly-mount")"
grep -Fq 'mode=readonly' <<<"$readonly_output"
# Id uslug musi byc stabilne i niezalezne dla roznych katalogow target.
unit_a="$(sed -n 's/.* units=\([^ ]*\).*/\1/p' <<<"$output")"
unit_b="$(sed -n 's/.* units=\([^ ]*\).*/\1/p' <<<"$readonly_output")"
[[ "$unit_a" != "$unit_b" ]]
[[ "$unit_a" == "$(sed -n 's/.* units=\([^ ]*\).*/\1/p' <<<"$(PATH="$BIN:$PATH" "$ROOT/fod.install" --target "$TMP/new-target" --mount-dir "$TMP/new-mount")")" ]]
grep -Eq 'units=fod-compose-[a-f0-9]{16}\.service,fod-mount-propagation-[a-f0-9]{16}\.service' <<<"$output"
grep -Eq 'units=fod-compose-[a-f0-9]{16}\.service,fod-mount-propagation-[a-f0-9]{16}\.service' <<<"$readonly_output"
ln -s "$TMP" "$TMP/alias-parent"
alias_plan="$(PATH="$BIN:$PATH" "$ROOT/fod.install" --target "$TMP/alias-parent/fresh-target" --mount-dir "$TMP/alias-mount")"
canonical_plan="$(PATH="$BIN:$PATH" "$ROOT/fod.install" --target "$TMP/fresh-target" --mount-dir "$TMP/canonical-mount")"
[[ "$(sed -n 's/.* units=\([^ ]*\).*/\1/p' <<<"$alias_plan")" == "$(sed -n 's/.* units=\([^ ]*\).*/\1/p' <<<"$canonical_plan")" ]]
output_access="$(PATH="$BIN:$PATH" "$ROOT/fod.install" install client --target "$TMP/new-target" --mount-dir "$TMP/new-mount" --allow-other)"
grep -Fq 'allow_other=true' <<<"$output_access"
if "$ROOT/fod.install" install pg --allow-other >"$TMP/out" 2>&1; then exit 1; fi
! grep -Eq '^(docker|psql|git|cargo) ' "$LOG"

grep -Fq 'IMAGE: PLAN (ghcr.io/stachwk/fod-client:3.5.28@sha256:328fafa639fbf23e887722ebce85fc9941ea2910cf969ae46b00fbd6a4c94f59)' <<<"$output"
legacy="$(PATH="$BIN:$PATH" "$ROOT/fod.install" --version 3.5.27 --target "$TMP/legacy" --mount-dir "$TMP/legacy-mount")"
grep -Fq 'fod-client:3.5.27@sha256:e450210a91a314b0d251481f004b5d9983a98d02732d816f8996876c62017b59' <<<"$legacy"
plan="$(PATH="$BIN:$PATH" "$ROOT/fod.install" uninstall --target "$TMP" --mount-dir "$TMP/new-mount" --dry-run)"
grep -Fq 'UNINSTALL PLAN:' <<<"$plan"
help="$(PATH="$BIN:$PATH" "$ROOT/fod.install" uninstall --help)"
grep -Fq 'fod.install uninstall' <<<"$help"
if PATH="$BIN:$PATH" "$ROOT/fod.install" uninstall --start --apply >"$TMP/out" 2>&1; then
  echo 'unsupported uninstall options unexpectedly passed' >&2; exit 1
fi
grep -Fq 'uninstall does not support' "$TMP/out"
grep -Fq "mount=$TMP/new-mount " <<<"$output"
client_mount() {
  PATH="$BIN:$PATH" "$ROOT/fod.install" install client --target "$1" --pg-database "$2" |
    sed -n 's/.* mount=\([^ ]*\) project=.*/\1/p'
}
mkdir "$TMP/a" "$TMP/b"
first="$(client_mount "$TMP/a/client-01" demo)"
[[ "$first" =~ ^/srv/fod/mounts/fod/client-01-[0-9a-f]{16}/[0-9a-f]{16}$ ]]
[[ "$first" == "$(client_mount "$TMP/a/client-01" demo)" ]]
[[ "$first" != "$(client_mount "$TMP/a/client-01" other)" ]]
[[ "$first" != "$(client_mount "$TMP/b/client-01" demo)" ]]
if PATH="$BIN:$PATH" "$ROOT/fod.install" install client --target "$TMP/client" --mount-dir "$TMP/a" >"$TMP/out" 2>&1; then exit 1; fi
grep -Fq 'Mountpoint already exists' "$TMP/out"

# The bundled healthcheck must let Compose interpolate the configured FSNAME
# at container runtime and verify the actual kernel FUSE type/source.
grep -Fq 'findmnt -rn -M /mnt/fod -o FSTYPE,SOURCE' "$ROOT/installer/templates/docker/3.5.28/compose.yaml"
grep -Fq 'fuse $$FOD_FUSE_FSNAME' "$ROOT/installer/templates/docker/3.5.28/compose.yaml"

# In-place planning keeps existing user files and derives a distinct stable
# mount path from the deployment and database identity.
mkdir -p "$TMP/in-place/runtime"
cp "$ROOT/installer/templates/docker/3.5.28/compose.yaml" "$TMP/in-place/compose.yaml"
cp "$ROOT/installer/templates/docker/3.5.28/.env.example" "$TMP/in-place/.env"
cp "$ROOT/installer/templates/docker/3.5.28/fod.ini.example" "$TMP/in-place/fod.ini"
sed -i 's/^FOD_PG_DATABASE=.*/FOD_PG_DATABASE=foddbname/; s/^FOD_PG_USER=.*/FOD_PG_USER=foduser/' "$TMP/in-place/.env"
sed -i 's/^dbname =.*/dbname = foddbname/; s/^user =.*/user = foduser/' "$TMP/in-place/fod.ini"
sed -i '/^allow_other =/a force_read_only = true' "$TMP/in-place/fod.ini"
cp "$TMP/in-place/.env" "$TMP/env.before"
cp "$TMP/in-place/fod.ini" "$TMP/ini.before"
output="$(PATH="$BIN:$PATH" "$ROOT/fod.install" --in-place --target "$TMP/in-place" --mount-dir "$TMP/mount-base" --pg-database foddbname --pg-user foduser)"
grep -Fq "$TMP/mount-base/fod-3-5-28/" <<<"$output"
grep -Fq 'mode=readonly' <<<"$output"
sed -i '/^force_read_only = true$/d' "$TMP/in-place/fod.ini"
preserved_mode="$(PATH="$BIN:$PATH" "$ROOT/fod.install" --in-place --target "$TMP/in-place" --mount-dir "$TMP/mount-base" --pg-database foddbname --pg-user foduser)"
grep -Fq 'mode=preserved' <<<"$preserved_mode"
sed -i '/^allow_other =/a force_read_only = true' "$TMP/in-place/fod.ini"
cmp "$TMP/env.before" "$TMP/in-place/.env"
cmp "$TMP/ini.before" "$TMP/in-place/fod.ini"
legacy_mode="$(PATH="$BIN:$PATH" "$ROOT/fod.install" install client --mode docker --in-place --target "$TMP/in-place" --mount-dir "$TMP/mount-base" --pg-database foddbname --pg-user foduser)"
grep -Fq 'mode=readonly' <<<"$legacy_mode"

# Bledne parametry musza zostac odrzucone przed uruchomieniem Dockera.
reject_client_options() {
  local expected=$1
  shift
  if PATH="$BIN:$PATH" "$ROOT/fod.install" install client "$@" >"$TMP/out" 2>&1; then
    exit 1
  fi
  grep -Fq "$expected" "$TMP/out"
}
reject_client_options "Missing value" --pg-host --dry-run --apply
reject_client_options "Invalid PostgreSQL port" --pg-port 18446744073709551617
reject_client_options "Unsupported characters" --mount-dir '/srv/fod/$client'
combined_remote_plan="$(PATH="$BIN:$PATH" "$ROOT/fod.install" install client --target "$TMP/combined-remote" --pg-container fod-pg-local --pg-host pg.example.test --pg-port 15432)"
grep -Fq 'mode=readwrite' <<<"$combined_remote_plan"

if PATH="$BIN:$PATH" "$ROOT/fod.install" install client --in-place --mode readwrite --target "$TMP/in-place" >"$TMP/out" 2>&1; then
  echo 'readonly in-place unexpectedly passed' >&2; exit 1
fi
grep -Fq -- 'cannot change the mode of an --in-place installation' "$TMP/out"
if PATH="$BIN:$PATH" "$ROOT/fod.install" install client --in-place --mode readonly --target "$TMP/in-place" >"$TMP/out" 2>&1; then
  echo 'readonly in-place unexpectedly passed' >&2; exit 1
fi
grep -Fq -- 'cannot change the mode of an --in-place installation' "$TMP/out"

# An explicit remote PostgreSQL target is read-only and mocked.
output="$(PATH="$BIN:$PATH" "$ROOT/fod.install" --mode readwrite --target "$TMP/remote-target" --mount-dir "$TMP/remote-mount" --pg-host pg.example.test --pg-user foduser)"
grep -Fq 'DRY RUN:' <<<"$output"
output="$(PSQL_MODE=fail PATH="$BIN:$PATH" "$ROOT/fod.install" --mode readwrite --target "$TMP/unavailable-target" --mount-dir "$TMP/unavailable-mount" --pg-host pg.example.test --pg-user foduser)"
[[ ! -e "$TMP/unavailable-target" && ! -e "$TMP/unavailable-mount" ]]
if PATH="$BIN:$PATH" "$ROOT/fod.install" install client --target "$TMP/remote-apply" --pg-host pg.example.test --pg-user foduser --apply >"$TMP/out" 2>&1; then exit 1; fi
grep -Fq 'requires --pg-container as a local credential source' "$TMP/out"

# User-supplied docs are subject to the same pinned manifest and file hashes.
mkdir -p "$TMP/docs/installer/templates/docker"
cp -a "$ROOT/installer/templates/docker/3.5.28" "$TMP/docs/installer/templates/docker/"
printf '\n# tampered\n' >>"$TMP/docs/installer/templates/docker/3.5.28/compose.yaml"
if PATH="$BIN:$PATH" "$ROOT/fod.install" --docs-dir "$TMP/docs" --target "$TMP/bad-doc-target" --mount-dir "$TMP/bad-doc-mount" >"$TMP/out" 2>&1; then
  echo 'tampered docs unexpectedly passed' >&2; exit 1
fi
grep -Fq 'Invalid SHA-256 for compose.yaml' "$TMP/out"

# Unsupported versions and absent native artifacts fail closed.
if PATH="$BIN:$PATH" "$ROOT/fod.install" --version 3.5.26 --target "$TMP/old-target" --mount-dir "$TMP/old-mount" >"$TMP/out" 2>&1; then
  echo 'unsupported template version unexpectedly passed' >&2; exit 1
fi
if PATH="$BIN:$PATH" "$ROOT/fod.install" --mode native --target "$TMP/native-target" --mount-dir "$TMP/native-mount" >"$TMP/out" 2>&1; then
  echo 'missing native artifact unexpectedly passed' >&2; exit 1
fi
grep -Fq 'No published, verified native FOD' "$TMP/out"

# Existing paths are rejected before any database or Docker probe, and no
# active FUSE mount is ever unmounted.
for flag in --apply --start; do
  if PATH="$BIN:$PATH" "$ROOT/fod.install" "$flag" >"$TMP/out" 2>&1; then
    echo "$flag unexpectedly passed" >&2; exit 1
  fi
done
: >"$LOG"
mkdir "$TMP/existing"
if PATH="$BIN:$PATH" "$ROOT/fod.install" --target "$TMP/existing" --mount-dir "$TMP/other" --pg-host pg.example.test --pg-user foduser >"$TMP/out" 2>&1; then
  echo 'existing target unexpectedly passed' >&2; exit 1
fi
grep -Fq 'Target exists' "$TMP/out"
[[ ! -s "$LOG" ]]
if grep -R -E 'umount[[:space:]]+(-[lf][[:space:]]+)?' "$ROOT/fod.install"; then
  echo 'installer contains an unmount command' >&2; exit 1
fi
[[ ! -e "$TMP/new-target" && ! -e "$TMP/new-mount" ]]


# Run the destructive branch only on a temporary fixture with fake commands.
export fixture="$TMP/fixture" FOD_INSTALL_SYSTEMD_DIR="$TMP/units" FOD_INSTALL_LOCK_FILE="$TMP/install.lock"
mkdir "$fixture" "$FOD_INSTALL_SYSTEMD_DIR"
touch "$fixture/fod-mount-session.lock"
cat > "$fixture/compose.override.yaml" <<EOF
    container_name: fod-client-0123456789abcdef
      FOD_FUSE_FSNAME: "fod:demo:0123456789abcdef"
        source: $TMP/demo
EOF
cat > "$FOD_INSTALL_SYSTEMD_DIR/fod-compose.service" <<EOF
WorkingDirectory=$fixture
ExecStop=/usr/bin/docker compose --env-file $fixture/.env -p demo -f $fixture/compose.yaml -f $fixture/compose.override.yaml stop -t 30 fod
EOF
echo "ExecStart=/usr/bin/mount --make-rshared $TMP/demo" > "$FOD_INSTALL_SYSTEMD_DIR/fod-mount-propagation.service"
cat > "$BIN/systemctl" <<'MOCK'
#!/bin/bash
case "$*" in
  *FragmentPath*) echo "$FOD_INSTALL_SYSTEMD_DIR/${!#}" ;;
  *NeedDaemonReload*) echo no ;;
  *"-p Restart "*) echo "${unit_restart:-no}" ;;
  *ActiveState*)
    if [[ "${!#}" == fod-compose.service && -f "$fixture/unit-stopped" ]]; then echo inactive; else echo "${unit_state:-inactive}"; fi ;;
  'stop fod-compose.service')
    echo "$*" >> "$CALL_LOG"
    [[ "${mock_stop_stuck:-no}" == yes ]] || touch "$fixture/unit-stopped" ;;
  'start fod-compose.service')
    echo "$*" >> "$CALL_LOG"
    rm -f "$fixture/stopped" "$fixture/unit-stopped"
    echo "2 1 0:7 / ${fixture%/*}/demo rw shared:2 - fuse fod:demo:0123456789abcdef rw" >> "${fixture%/*}/mountinfo" ;;
  show*) ;;
  *) echo "$*" >> "$CALL_LOG" ;;
esac
MOCK
cat > "$BIN/docker" <<'MOCK'
#!/bin/bash
case "$*" in
  ps*) echo "${existing_client:-}" ;;
  *'.Id'*) printf '%064d\n' 1 ;;
  *HostConfig.RestartPolicy.Name*) echo "${docker_restart:-no}" ;;
  *working_dir*) echo "$fixture|demo|fod|${fixture%/*}/demo" ;;
  compose*) exit 0 ;;
  *Config.Env*)
    echo FOD_FUSE_FSNAME=fod:demo:0123456789abcdef
    sed -n 's/^      FOD_ALLOW_OTHER: "\(.*\)"$/FOD_ALLOW_OTHER=\1/p' "$fixture/compose.override.yaml" ;;
  *'health='*) echo "${mock_state:-exited} health=none image=test" ;;
  *State.Health*) echo 'running|healthy' ;;
  *session.lock*) echo "$fixture/fod-mount-session.lock" ;;
  *State.Status*) if [[ -f "$fixture/stopped" ]]; then echo exited; else echo "$mock_state"; fi ;;
  'stop --signal SIGTERM --timeout -1 '*)
    touch "$fixture/stopped"
    sed -i '2,$d' "${fixture%/*}/mountinfo" ;;
  'rm '*) echo "$*" >> "$CALL_LOG" ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "$BIN/systemctl" "$BIN/docker"
: > "$LOG"
sed "s|/proc/self/mountinfo|$TMP/mountinfo|g" "$ROOT/fod.install" > "$TMP/status.sh"
echo "1 0 8:1 $TMP/demo $TMP/demo rw shared:1 - ext4 /dev/test rw" > "$TMP/mountinfo"
output="$(PATH="$BIN:$PATH" bash "$TMP/status.sh" status --target "$fixture")"
grep -Fq 'STATUS: PREPARED' <<<"$output"
# Aktywna jednostka bez klienta lub FUSE nie oznacza gotowosci.
if unit_state=active PATH="$BIN:$PATH" bash "$TMP/status.sh" status --target "$fixture" >"$TMP/out" 2>&1; then exit 1; fi
grep -Fq 'active but container is missing' "$TMP/out"
for state in exited running; do
  if unit_state=active existing_client=fod-client-0123456789abcdef mock_state="$state" PATH="$BIN:$PATH" bash "$TMP/status.sh" status --target "$fixture" >"$TMP/out" 2>&1; then exit 1; fi
  grep -Fq 'active but FOD is not mounted and running' "$TMP/out"
done
[[ ! -s "$LOG" ]]
# Ta sama instalacja moze byc odczytana po nowych nazwach, obok starych.
(
  export FOD_INSTALL_SYSTEMD_DIR="$TMP/instance-units"
  mkdir -p "$FOD_INSTALL_SYSTEMD_DIR"
  sid="$(printf '%s' "$fixture" | sha256sum | cut -c1-16)"
  cp "$TMP/units/fod-compose.service" "$FOD_INSTALL_SYSTEMD_DIR/fod-compose-$sid.service"
  cp "$TMP/units/fod-mount-propagation.service" "$FOD_INSTALL_SYSTEMD_DIR/fod-mount-propagation-$sid.service"
  output="$(PATH="$BIN:$PATH" bash "$TMP/status.sh" status --target "$fixture")"
  grep -Fq "fod-compose-$sid.service=inactive" <<<"$output"
  grep -Fq "fod-mount-propagation-$sid.service=inactive" <<<"$output"
  [[ -f "$TMP/units/fod-compose.service" ]]
)
# Sprawdz zmiane uprawnien i powrot do ustawienia domyslnego na atrapach.
(
  export PATH="$BIN:$PATH" FOD_INSTALL_SYSTEMD_DIR="$TMP/access-units"
  cp -a "$TMP/units" "$FOD_INSTALL_SYSTEMD_DIR"
  file="$FOD_INSTALL_SYSTEMD_DIR/fod-compose.service"
  sed -n 's/^ExecStop=/ExecStart=/;s/ stop -t 30 fod$/ up -d --no-deps fod/p' "$file" > "$TMP/access-start"
  cat "$TMP/access-start" >> "$file"
  mkdir "$TMP/demo"
  touch "$fixture/.env" "$fixture/compose.yaml"
  echo "        source: $fixture/fod-mount-session.lock" >> "$fixture/compose.override.yaml"
  printf '[fod]\nallow_other = false\n' > "$fixture/fod.ini"
  config=(bash "$TMP/status.sh" configure client --target "$fixture")
  "${config[@]}" --allow-other --dry-run >"$TMP/out"
  grep -Fxq 'allow_other = false' "$fixture/fod.ini"
  if "${config[@]}" --allow-other --no-allow-other >"$TMP/out" 2>&1; then exit 1; fi
  if (( EUID == 0 )); then
    export existing_client=fod-client-0123456789abcdef mock_state=running unit_state=active
    echo "2 1 0:7 / $TMP/demo rw shared:2 - fuse fod:demo:0123456789abcdef rw" >> "$TMP/mountinfo"
    for policy in unit_restart=always docker_restart=unless-stopped; do
      if env "$policy" "${config[@]}" --allow-other --apply >"$TMP/out" 2>&1; then exit 1; fi
      grep -Fq "Automatic restart enabled" "$TMP/out"
      [[ ! -e "$fixture/stopped" && ! -s "$LOG" ]]
      grep -Fxq "allow_other = false" "$fixture/fod.ini"
    done
    "${config[@]}" --allow-other --apply >"$TMP/out"
    grep -Fxq 'allow_other = true' "$fixture/fod.ini"
    grep -Fxq '      FOD_ALLOW_OTHER: "true"' "$fixture/compose.override.yaml"
    "${config[@]}" --allow-other --apply >"$TMP/out"
    grep -Fq 'already configured' "$TMP/out"
    "${config[@]}" --no-allow-other --apply >"$TMP/out"
    grep -Fxq 'allow_other = false' "$fixture/fod.ini"
    [[ "$(grep -Fxc 'start fod-compose.service' "$LOG")" == 2 ]]
    sed -i '2,$d' "$TMP/mountinfo"
    : > "$LOG"
  fi
)
# Usuwanie osieroconych jednostek sprawdzamy tylko w katalogu tymczasowym.
(
  export PATH="$BIN:$PATH" FOD_INSTALL_SYSTEMD_DIR="$TMP/orphans"
  cp -a "$TMP/units" "$FOD_INSTALL_SYSTEMD_DIR"
  file="$FOD_INSTALL_SYSTEMD_DIR/fod-compose.service"
  sed -i "s|$fixture|$TMP/missing|g" "$file"
  sed -n 's/^ExecStop=/ExecStart=/;s/ stop -t 30 fod$/ up -d --no-deps fod/p' "$file" > "$TMP/start"
  cat "$TMP/start" >> "$file"
  cleanup=(bash "$TMP/status.sh" uninstall client --target "$TMP/missing" --orphaned-units)
  "${cleanup[@]}" --dry-run >"$TMP/out"
  grep -Fq "Orphaned units" "$TMP/out"
  if unit_state=active "${cleanup[@]}" >"$TMP/out" 2>&1; then exit 1; fi
  if existing_client="fod-client-old|fod|$TMP/missing" "${cleanup[@]}" >"$TMP/out" 2>&1; then exit 1; fi
  if existing_client='fod-client-unknown|fod|' "${cleanup[@]}" >"$TMP/out" 2>&1; then exit 1; fi
  grep -Fq 'Cannot establish ownership' "$TMP/out"
  if existing_client='some-container|fod|' "${cleanup[@]}" >"$TMP/out" 2>&1; then exit 1; fi
  grep -Fq 'Cannot establish ownership' "$TMP/out"
  # Odrzuc brak etykiety, sciezki wzgledne i niekanoniczne.
  for unknown in 'fod-client-old||' 'other|fod|relative' 'fod-client-old|fod|/opt/../opt/another' 'fod-client-old|fod|/'; do
    if existing_client="$unknown" "${cleanup[@]}" --dry-run >"$TMP/out" 2>&1; then exit 1; fi
    grep -Fq 'Cannot establish ownership' "$TMP/out"
  done
  # Inne klienty nie blokuja czyszczenia obcych osieroconych jednostek.
  existing_client='fod-client-other|fod|/opt/another' "${cleanup[@]}" --dry-run >"$TMP/out"
  cp "$TMP/mountinfo" "$TMP/original"
  echo "2 1 0:7 / $TMP/demo rw - fuse fod:other rw" >> "$TMP/mountinfo"
  if "${cleanup[@]}" >"$TMP/out" 2>&1; then exit 1; fi
  mv "$TMP/original" "$TMP/mountinfo"
  [[ -f "$file" && ! -s "$LOG" ]]
  if (( EUID == 0 )); then
    cp "$file" "$TMP/expected-unit"
    "${cleanup[@]}" --apply >"$TMP/out"
    [[ ! -e "$file" ]]
    cmp "$FOD_INSTALL_SYSTEMD_DIR"/.fod-backup.*/fod-compose.service "$TMP/expected-unit"
    if grep -Eq '^(rm |stop fod-compose)' "$LOG"; then exit 1; fi
    : > "$LOG"
  fi
)
echo "2 1 0:7 / $TMP/demo rw - fuse fod:other rw" >> "$TMP/mountinfo"
if PATH="$BIN:$PATH" bash "$TMP/status.sh" status --target "$fixture" >"$TMP/out" 2>&1; then exit 1; fi
grep -Fq 'mount_state=ambiguous' "$TMP/out"
[[ ! -s "$LOG" ]]
for alias in client fod; do
  PATH="$BIN:$PATH" "$ROOT/fod.install" uninstall "$alias" --target "$fixture" --dry-run >"$TMP/out"
done
cp -a "$FOD_INSTALL_SYSTEMD_DIR" "$TMP/saved"
for mock_state in running exited; do
  export mock_state
  if PATH="$BIN:$PATH" "$ROOT/fod.install" uninstall --target "$fixture" --apply >"$TMP/out" 2>&1; then
    [[ "$mock_state" == exited && ! -e "$FOD_INSTALL_SYSTEMD_DIR/fod-compose.service" ]]
    grep -Fxq "rm $(printf '%064d' 1)" "$LOG"
    [[ -f "$fixture/compose.override.yaml" ]]
  else
    [[ ! -s "$LOG" ]]
    if (( EUID )); then grep -q 'requires root' "$TMP/out"
    else [[ "$mock_state" == running ]] && grep -q 'Stop the FOD client first' "$TMP/out" || exit 1
    fi
  fi
done
if (( ! EUID )); then
  cp "$TMP/saved/"* "$FOD_INSTALL_SYSTEMD_DIR/"
  sed -i '2,$d' "$TMP/mountinfo"
  for mid in 2 3; do
    echo "$mid 1 0:7 / $TMP/demo rw shared:2 - fuse fod:demo:0123456789abcdef rw" >> "$TMP/mountinfo"
  done
  mock_state=running PATH="$BIN:$PATH" bash "$TMP/status.sh" uninstall client --target "$fixture" --stop --apply >"$TMP/out"
  [[ -f "$fixture/stopped" && ! -e "$FOD_INSTALL_SYSTEMD_DIR/fod-compose.service" ]]
fi
output="$(PATH="$BIN:$PATH" "$ROOT/fod.install" install client --target "$TMP/client" --mount-dir "$TMP/client-mount")"
grep -Fq 'IMAGE: PLAN' <<<"$output"
cat > "$BIN/docker" <<'MOCK'
#!/bin/bash
case "$1 $2" in
  'ps -a') echo "${occupied:-}" ;;
  'network ls') echo fod-pg-network ;;
  'network inspect')
    if [[ "$*" != *'{{len .Containers}}'* ]]; then printf '%064d|fod-pg-network|bridge|local|%s\n' 1 "$primary_target"
    else printf '%064d|fod-pg-network|%s|local|%s|||\n' 1 "${network_driver:-bridge}" "${members:-0}"; fi ;;
  inspect*)
    case "$*" in
      *HostConfig.NetworkMode*) printf '%064d\n' 1 ;;
      *HostConfig.PortBindings*) echo '{}' ;;
      *Config.Image*) printf 'ghcr.io/stachwk/postgres-18-fod-32k@sha256:986b732e28d2c185e846e801730011a39600f66bb223aaf773c56e83f30aa0ec|["postgres","-c","wal_level=replica","-c","max_wal_senders=64","-c","max_replication_slots=32","-c","max_slot_wal_keep_size=4GB"]|1|bind|%s/data|/var/lib/postgresql\n' "$primary_target" ;;
      *'.Config.Env'*) cat "$primary_target/.env" ;;
      *) exit 99 ;;
    esac ;;
  *) exit 99 ;;
esac
MOCK
for bad in members=1 network_driver=overlay; do
  if env "$bad" PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --target "$TMP/pg" >"$TMP/out" 2>&1; then exit 1; fi
  grep -Fq 'is occupied or is not owned' "$TMP/out"
done
PATH="$BIN:$PATH" "$ROOT/fod.install" uninstall pg --target "$TMP/pg" >"$TMP/out"
grep -Fq 'Nothing to remove' "$TMP/out"
output="$(PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --target "$TMP/pg")"
grep -Fq 'PostgreSQL 18.7 (32 KiB)' <<<"$output"
grep -Fq 'mode=standalone' <<<"$output"
[[ ! -e "$TMP/pg" ]]
if PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --mode unknown --target "$TMP/pg-bad-mode" >"$TMP/out" 2>&1; then exit 1; fi
grep -Fq 'Unknown PostgreSQL mode' "$TMP/out"
if PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --mode slave --target "$TMP/pg-bad-slave" --primary-host db.example.net >"$TMP/out" 2>&1; then exit 1; fi
grep -Fq 'requires --primary-target or --replication-env-file' "$TMP/out"
cat > "$TMP/replication.env" <<'EOF'
POSTGRES_DB=foddbname
POSTGRES_USER=foduser
POSTGRES_PASSWORD=0123456789abcdef0123456789abcdef
FOD_REPLICATION_USER=fod_repl
FOD_REPLICATION_PASSWORD=abcdef0123456789abcdef0123456789
EOF
chmod 600 "$TMP/replication.env"
output="$(PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --mode slave --target "$TMP/pg-slave-1" --network fod-remote --primary-host db.example.net --primary-port 55432 --replication-env-file "$TMP/replication.env")"
grep -Fq 'mode=slave' <<<"$output"
grep -Fq 'db.example.net:55432' <<<"$output"
output="$(PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --mode master --target "$TMP/pg-master")"
grep -Fq 'mode=master' <<<"$output"
output="$(PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --mode master --target "$TMP/pg-published-master" --publish-port 55432 --bind-address 0.0.0.0)"
grep -Fq 'mode=master' <<<"$output"
output="$(PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --mode slave --target "$TMP/pg-published-slave" --primary-host db.example.net --replication-env-file "$TMP/replication.env" --publish-port 55442 --bind-address 192.168.1.185)"
grep -Fq 'mode=slave' <<<"$output"
if PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --target "$TMP/pg-bad-publish" --publish-port 5432 >"$TMP/out" 2>&1; then exit 1; fi
grep -Fq 'require --mode master or slave' "$TMP/out"
mkdir -p "$TMP/local-master/data"
cat > "$TMP/local-master/.env" <<'EOF'
POSTGRES_DB=foddbname
POSTGRES_USER=foduser
POSTGRES_PASSWORD=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
FOD_PG_MODE=master
FOD_PG_CONTAINER=fod-pg-primary-1
FOD_REPLICATION_USER=fod_repl
FOD_REPLICATION_PASSWORD=abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789
FOD_NETWORK=fod-pg-network
EOF
cp "$ROOT/installer/postgres/master-init.sh" "$TMP/local-master/master-init.sh"
primary_target="$TMP/local-master" occupied=fod-pg-primary-1 output="$(primary_target="$TMP/local-master" occupied=fod-pg-primary-1 PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --mode slave --target "$TMP/pg-local-slave" --primary-container fod-pg-primary-1 --primary-target "$TMP/local-master")"
grep -Fq 'mode=slave' <<<"$output"
grep -Fq 'Using primary FOD network' <<<"$output"
if "$ROOT/fod.install" install pg --in-place >"$TMP/out" 2>&1; then exit 1; fi
if (( EUID == 0 )); then
  cat > "$BIN/docker" <<'MOCK'
#!/bin/bash
echo "$1" >> "$CALL_LOG"
case "$1" in
  ps) echo "${occupied:-}" ;;
  inspect)
    case "$*" in
      *'.Config.Env'*) cat "$pg_fixture/.env" ;;
      *'.State.Health.Status'*) echo healthy ;;
      *'.HostConfig.NetworkMode'*)
        printf '/fod-pg-primary-1|%s|ghcr.io/stachwk/postgres-18-fod-32k@sha256:986b732e28d2c185e846e801730011a39600f66bb223aaf773c56e83f30aa0ec|%s|1|bind|%s/data|/var/lib/postgresql\n' "$pg_state" "${mock_network:-$(printf '%064d' 1)}" "$pg_fixture" ;;
      *) printf '%064d\n' 2 ;;
    esac ;;
  network)
    case "$2" in
      ls) echo fod-pg-network ;;
      create) printf '%064d\n' 3 ;;
      inspect)
        if [[ "$4" == '{{.Id}}' ]]; then printf '%064d\n' 1; exit 0; fi
        if [[ "$*" == *'.Id'* ]]; then printf '%064d|fod-pg-network|bridge|local|0|||\n' 1
        else echo 0; fi ;;
      *) exit 99 ;;
    esac ;;
  pull|start) ;;
  run)
    if [[ "$*" == *'--network container:'* ]]; then
      [[ "$*" == *'mkfs.fod init --block-size 32768'* ]] || exit 93
      read -r pass && read -r admin || exit 94
      [[ "$pass" == "$(sed -n 's/^POSTGRES_PASSWORD=//p' "$pg_fixture/.env")" &&
         "$admin" == "$(cat "$pg_fixture/schema-admin.password")" &&
         "$pass" != "$admin" && "$*" != *"$admin"* && "$*" != *"$pass"* ]] || exit 95
      exit 0
    fi
    # Uruchom rzeczywisty filtr katalogow bez zmiany praw na hoscie.
    [[ "$*" == *'--network none --user 0:0 --entrypoint /bin/sh'* ]] || exit 90
    data="${10#type=bind,src=}"
    data="${data%,dst=*}"
    [[ "$data" == "$test_pg_data" ]] || exit 91
    script="${!#}"
    cd "$data" || exit 92
    script="${script/cd \/var\/lib\/postgresql/cd .}"
    /bin/sh -cu "chown() { :; }; chmod() { :; }; gosu() { :; }; $script" ;;
  create) echo testid ;;
  exec)
    case "$3" in
      'FOD_SQL=SHOW block_size') echo 32768 ;;
      *to_regnamespace*) echo "$db_state" ;;
      *fod.schema_version*) echo '44|false' ;;
      *) echo --with-blocksize=32 ;;
    esac ;;
  *) exit 99 ;;
esac
MOCK
  : > "$LOG"
  export test_pg_data="$TMP/pg/data"
  if occupied=fod-pg-primary-1 PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --target "$TMP/pg" --apply >"$TMP/out" 2>&1; then exit 1; fi
  [[ ! -e "$TMP/pg" ]]
  grep -Fq 'already exists' "$TMP/out"
  PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --target "$TMP/pg" --apply --start >"$TMP/out"
  grep -Fq 'block_size=32768' "$TMP/out"
  [[ "$(stat -c %a "$TMP/pg/.env")" == 600 ]]
  grep -Eq '^POSTGRES_PASSWORD=[a-f0-9]{64}$' "$TMP/pg/.env"
  grep -Fxq create "$LOG"
  grep -Fxq start "$LOG"
  export test_pg_data="$TMP/pg-master/data"
  PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --mode master --target "$TMP/pg-master" --apply >"$TMP/out"
  grep -Fq 'Created fod-pg-primary-1' "$TMP/out"
  grep -Fxq 'FOD_PG_MODE=master' "$TMP/pg-master/.env"
  grep -Eq '^FOD_REPLICATION_PASSWORD=[a-f0-9]{64}$' "$TMP/pg-master/.env"
  [[ -f "$TMP/pg-master/master-init.sh" ]]
  export test_pg_data="$TMP/pg-slave-1/data"
  PATH="$BIN:$PATH" "$ROOT/fod.install" install pg --mode slave --target "$TMP/pg-slave-1" --network fod-remote --primary-host db.example.net --primary-port 55432 --replication-env-file "$TMP/replication.env" --publish-port 55442 --bind-address 192.168.1.185 --apply >"$TMP/out"
  grep -Fq 'Created fod-pg-slave-1-' "$TMP/out"
  grep -Fxq 'FOD_PG_MODE=slave' "$TMP/pg-slave-1/.env"
  grep -Fq 'FOD_PRIMARY_HOST=db.example.net' "$TMP/pg-slave-1/.env"
  grep -Eq '^FOD_REPLICA_SLOT=fod_replica_[a-f0-9]{16}$' "$TMP/pg-slave-1/.env"
  grep -Fxq 'FOD_PG_PUBLISH_PORT=55442' "$TMP/pg-slave-1/.env"
  grep -Fxq 'FOD_PG_BIND_ADDRESS=192.168.1.185' "$TMP/pg-slave-1/.env"
  [[ -f "$TMP/pg-slave-1/replica-entrypoint.sh" ]]
  grep -Fq -- '-c max_wal_senders=64' "$TMP/pg-slave-1/replica-entrypoint.sh"
  grep -Fq -- '-c max_replication_slots=32' "$TMP/pg-slave-1/replica-entrypoint.sh"
  export test_pg_data="$TMP/pg/data"
  # Wznowienie korzysta z istniejacego kontenera i zachowuje dane logowania.
  (
    export occupied=fod-pg-primary-1 pg_fixture="$TMP/pg" PATH="$BIN:$PATH"
    cp "$pg_fixture/.env" "$TMP/pg-before"
    : > "$LOG"
    pg_state=created "$ROOT/fod.install" install pg --target "$pg_fixture" --apply --start >"$TMP/out"
    grep -Fxq start "$LOG"
    if grep -Eq '^(create|pull|rm)$' "$LOG"; then exit 1; fi
    cmp "$TMP/pg-before" "$pg_fixture/.env"
    # Istniejacy uruchomiony kontener: plan i start nie zmieniaja stanu.
    : > "$LOG"
    pg_state=running "$ROOT/fod.install" install pg --target "$pg_fixture" --dry-run >"$TMP/out"
    grep -Fq 'state=running. No changes made.' "$TMP/out"
    pg_state=running "$ROOT/fod.install" install pg --target "$pg_fixture" --apply --start >"$TMP/out"
    grep -Fq 'already running' "$TMP/out"
    if grep -Eq '^(create|pull|rm|run|start)
    : > "$LOG"
    mock_network=fod-pg-network pg_state=created "$ROOT/fod.install" install pg --target "$pg_fixture" --apply --start >"$TMP/out"
    grep -Fxq start "$LOG"
    : > "$LOG"
    if mock_network=other pg_state=created "$ROOT/fod.install" install pg --target "$pg_fixture" --apply --start >"$TMP/out" 2>&1; then exit 1; fi
    grep -Fq 'network mismatch' "$TMP/out"
    if pg_state=exited "$ROOT/fod.install" install pg --target "$pg_fixture" --apply --start >"$TMP/out"; then exit 1; fi
    if pg_state=created "$ROOT/fod.install" install pg --target "$pg_fixture" --pg-user other --apply --start >"$TMP/out"; then exit 1; fi
    if grep -Fxq start "$LOG"; then exit 1; fi
    mkdir -p "$pg_fixture/data/18/docker"
    repair=(install pg --target "$pg_fixture" --apply --start --repair-permissions)
    pg_state=exited "$ROOT/fod.install" "${repair[@]}" >"$TMP/out"
    grep -Fxq start "$LOG"
    : > "$LOG"
    touch "$pg_fixture/data/18/docker/PG_VERSION"
    if pg_state=exited "$ROOT/fod.install" "${repair[@]}" >"$TMP/out" 2>&1; then exit 1; fi
    if grep -Fxq start "$LOG"; then exit 1; fi
    cmp "$TMP/pg-before" "$pg_fixture/.env"
    # Inicjalizacja jest jawna i jednorazowa. Sprawdz brak zmian przy ponowieniu.
    export pg_state=running
    init=(init pg --target "$pg_fixture")
    : > "$LOG"
    db_state=EMPTY "$ROOT/fod.install" "${init[@]}" --dry-run >"$TMP/out"
    if db_state=NONEMPTY "$ROOT/fod.install" "${init[@]}" >"$TMP/out" 2>&1; then exit 1; fi
    [[ ! -e "$pg_fixture/schema-admin.password" ]]
    db_state=EMPTY "$ROOT/fod.install" "${init[@]}" >"$TMP/out"
    grep -Fq 'INIT: PASS' "$TMP/out"
    [[ "$(stat -c %a "$pg_fixture/schema-admin.password")" == 600 ]]
    cp "$pg_fixture/schema-admin.password" "$TMP/admin-before"
    db_state=EXISTING "$ROOT/fod.install" "${init[@]}" >"$TMP/out"
    cmp "$TMP/admin-before" "$pg_fixture/schema-admin.password"
    [[ "$(grep -Fxc run "$LOG")" == 1 ]]
    cmp "$TMP/pg-before" "$pg_fixture/.env"
  )
  cat > "$BIN/docker" <<'MOCK'
#!/bin/bash
case "$*" in
  ps*) echo fod-pg-primary-1 ;;
  *'.Id'*) printf '%064d\n' 1 ;;
  *'{{range .Mounts}}{{.Type}}'*) echo "/fod-pg-primary-1|ghcr.io/stachwk/postgres-18-fod-32k@sha256:986b732e28d2c185e846e801730011a39600f66bb223aaf773c56e83f30aa0ec|bind|${fixture%/*}/pg/data|/var/lib/postgresql;" ;;
  *'.Config.Image'*) echo "/fod-pg-primary-1|ghcr.io/stachwk/postgres-18-fod-32k@sha256:986b732e28d2c185e846e801730011a39600f66bb223aaf773c56e83f30aa0ec|1|bind|${fixture%/*}/pg/data|/var/lib/postgresql" ;;
  *State.Status*) echo "$mock_state" ;;
  'rm '*) echo "$*" >> "$CALL_LOG" ;;
  *) exit 99 ;;
esac
MOCK
  : > "$LOG"
  if mock_state=running PATH="$BIN:$PATH" "$ROOT/fod.install" uninstall pg --target "$TMP/pg" --apply >"$TMP/out" 2>&1; then exit 1; fi
  [[ ! -s "$LOG" ]]
  mock_state=exited PATH="$BIN:$PATH" "$ROOT/fod.install" uninstall pg --target "$TMP/pg" --apply >"$TMP/out"
  grep -Fxq "rm $(printf '%064d' 1)" "$LOG"
  [[ -d "$TMP/pg/data" && -f "$TMP/pg/.env" ]]
fi
echo 'OK fod-install-independent'
 "$LOG"; then exit 1; fi
    cmp "$TMP/pg-before" "$pg_fixture/.env"
    # Ten sam kontener z nazwa sieci zamiast jej ID.
    : > "$LOG"
    mock_network=fod-pg-network pg_state=created "$ROOT/fod.install" install pg --target "$pg_fixture" --apply --start >"$TMP/out"
    grep -Fxq start "$LOG"
    : > "$LOG"
    if mock_network=other pg_state=created "$ROOT/fod.install" install pg --target "$pg_fixture" --apply --start >"$TMP/out" 2>&1; then exit 1; fi
    grep -Fq 'network mismatch' "$TMP/out"
    if pg_state=exited "$ROOT/fod.install" install pg --target "$pg_fixture" --apply --start >"$TMP/out"; then exit 1; fi
    if pg_state=created "$ROOT/fod.install" install pg --target "$pg_fixture" --pg-user other --apply --start >"$TMP/out"; then exit 1; fi
    if grep -Fxq start "$LOG"; then exit 1; fi
    mkdir -p "$pg_fixture/data/18/docker"
    repair=(install pg --target "$pg_fixture" --apply --start --repair-permissions)
    pg_state=exited "$ROOT/fod.install" "${repair[@]}" >"$TMP/out"
    grep -Fxq start "$LOG"
    : > "$LOG"
    touch "$pg_fixture/data/18/docker/PG_VERSION"
    if pg_state=exited "$ROOT/fod.install" "${repair[@]}" >"$TMP/out" 2>&1; then exit 1; fi
    if grep -Fxq start "$LOG"; then exit 1; fi
    cmp "$TMP/pg-before" "$pg_fixture/.env"
    # Inicjalizacja jest jawna i jednorazowa. Sprawdz brak zmian przy ponowieniu.
    export pg_state=running
    init=(init pg --target "$pg_fixture")
    : > "$LOG"
    db_state=EMPTY "$ROOT/fod.install" "${init[@]}" --dry-run >"$TMP/out"
    if db_state=NONEMPTY "$ROOT/fod.install" "${init[@]}" >"$TMP/out" 2>&1; then exit 1; fi
    [[ ! -e "$pg_fixture/schema-admin.password" ]]
    db_state=EMPTY "$ROOT/fod.install" "${init[@]}" >"$TMP/out"
    grep -Fq 'INIT: PASS' "$TMP/out"
    [[ "$(stat -c %a "$pg_fixture/schema-admin.password")" == 600 ]]
    cp "$pg_fixture/schema-admin.password" "$TMP/admin-before"
    db_state=EXISTING "$ROOT/fod.install" "${init[@]}" >"$TMP/out"
    cmp "$TMP/admin-before" "$pg_fixture/schema-admin.password"
    [[ "$(grep -Fxc run "$LOG")" == 1 ]]
    cmp "$TMP/pg-before" "$pg_fixture/.env"
  )
  cat > "$BIN/docker" <<'MOCK'
#!/bin/bash
case "$*" in
  ps*) echo fod-pg-primary-1 ;;
  *'.Id'*) printf '%064d\n' 1 ;;
  *'{{range .Mounts}}{{.Type}}'*) echo "/fod-pg-primary-1|ghcr.io/stachwk/postgres-18-fod-32k@sha256:986b732e28d2c185e846e801730011a39600f66bb223aaf773c56e83f30aa0ec|bind|${fixture%/*}/pg/data|/var/lib/postgresql;" ;;
  *'.Config.Image'*) echo "/fod-pg-primary-1|ghcr.io/stachwk/postgres-18-fod-32k@sha256:986b732e28d2c185e846e801730011a39600f66bb223aaf773c56e83f30aa0ec|1|bind|${fixture%/*}/pg/data|/var/lib/postgresql" ;;
  *State.Status*) echo "$mock_state" ;;
  'rm '*) echo "$*" >> "$CALL_LOG" ;;
  *) exit 99 ;;
esac
MOCK
  : > "$LOG"
  if mock_state=running PATH="$BIN:$PATH" "$ROOT/fod.install" uninstall pg --target "$TMP/pg" --apply >"$TMP/out" 2>&1; then exit 1; fi
  [[ ! -s "$LOG" ]]
  mock_state=exited PATH="$BIN:$PATH" "$ROOT/fod.install" uninstall pg --target "$TMP/pg" --apply >"$TMP/out"
  grep -Fxq "rm $(printf '%064d' 1)" "$LOG"
  [[ -d "$TMP/pg/data" && -f "$TMP/pg/.env" ]]
fi
echo 'OK fod-install-independent'
