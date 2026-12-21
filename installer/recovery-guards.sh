#!/bin/bash
# Wspolne kontrole instalatora i supervisora; bez operacji start/stop.
# Kontekst: id, TARGET, path oraz funkcje fail, info, mount_state, verify_client_identity.
verify_client_stopped() {
  local stopped_state layer
  stopped_state="$(docker inspect -f '{{.State.Status}}' "$id")" || fail "Cannot verify stopped container"
  [[ "$stopped_state" == exited ]] || fail "Client shutdown not confirmed: $stopped_state"
  layer="$(mount_state)" || fail "Cannot verify mount after shutdown"
  [[ "$layer" == bind ]] || fail "Client mount is not released: $layer"
}

# Kontrola gotowosci do odzyskania klienta, bez uruchamiania kontenera.
# Blokada jest tylko probowana; frontend musi przejac ja samodzielnie.
verify_client_recovery_ready() (
  local lock="$1" expected_id="$2" actual_lock policy contents
  [[ "$expected_id" =~ ^[a-f0-9]{64}$ ]] || fail "Invalid expected recovery container ID"
  verify_client_identity
  [[ "$id" == "$expected_id" ]] || fail "Recovery container ID changed"
  verify_client_stopped
  policy="$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$id")" ||
    fail "Cannot inspect Docker restart policy"
  [[ "$policy" == no ]] || fail "Docker automatic restart is enabled"
  [[ "$lock" == "$TARGET/fod-mount-session.lock" || "$lock" =~ ^"$TARGET"/runtime/fod-mount-session-[0-9.]+\.lock$ ]] ||
    fail "Unknown recovery session lock"
  [[ -f "$lock" && ! -L "$lock" ]] || fail "Invalid recovery session lock"
  actual_lock="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/run/fod/mount-session.lock"}}{{.Source}}{{end}}{{end}}' "$id")" ||
    fail "Cannot inspect recovery session lock"
  [[ "$actual_lock" == "$lock" ]] || fail "Client lock mismatch"
  exec 9<"$lock" || fail "Cannot open recovery session lock"
  flock -n 9 || fail "Client session is still locked"
  verify_client_stopped
  contents="$(find "$path" -mindepth 1 -maxdepth 1 -print -quit)" ||
    fail "Cannot inspect recovery mount directory"
  [[ -z "$contents" ]] || fail "Recovery mount directory is not empty"
  info "RECOVERY PREFLIGHT: PASS (container=$id mount=$path)"
)
