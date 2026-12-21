#!/bin/bash
# Wywoluj po anulowaniu recovery; marker musi pozostac aktywny.
# Nie wymuszaj SIGKILL ani odmontowania. Blad CLI nie potwierdza stop.
recovery_stop_checked() (
  [[ $# == 7 ]] || return 2
  local runtime="$1" expected="$2" name="$3" target="$4" project="$5" path="$6" fs="$7" actual state layer
  [[ "$expected" =~ ^[a-f0-9]{64}$ ]] || return 2
  recovery_admin_cancel "$runtime" || return 1
  actual="$(recovery_client_id "$name" "$target" "$project" "$path" "$fs" "$expected")" || return 1
  [[ "$actual" == "$expected" ]] || return 1
  state="$(recovery_bounded_command 10 2 /usr/bin/docker inspect -f '{{.State.Status}}' "$expected")" || return 1
  case "$state" in
    running)
      recovery_bounded_command 60 2 /usr/bin/docker stop --signal SIGTERM --timeout -1 "$expected" >/dev/null || return 1 ;;
    exited|created) ;;
    *) return 1 ;;
  esac
  state="$(recovery_bounded_command 10 2 /usr/bin/docker inspect -f '{{.State.Status}}' "$expected")" || return 1
  [[ "$state" == exited || "$state" == created ]] || return 1
  layer="$(mount_state)" || return 1
  [[ "$layer" == bind ]] || return 1
  # Kontrola blokady sesji pozostaje osobnym warunkiem configure/uninstall.
)
