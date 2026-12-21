#!/bin/bash
# Uruchom tylko zweryfikowany kontener, bez odtwarzania przez Compose.
# Wywoluj pod kontrola supervisora, po synchronizacji zatrzymania administracyjnego.
recovery_start_checked() (
  [[ $# == 4 ]] || return 2
  local expected="$1" lock="$2" schema="$3" version="$4" state
  [[ "$expected" =~ ^[a-f0-9]{64}$ ]] || return 2
  # Najpierw sprawdz tozsamosc i stan przed uzyciem danych klienta.
  verify_client_recovery_ready "$lock" "$expected" || return 1
  recovery_postgres_docker_ready "$expected" "$schema" "$version" || return 1
  # Powtorz kontrole po potencjalnie dlugiej operacji SQL.
  verify_client_recovery_ready "$lock" "$expected" || return 1
  # Nie ponawiaj startu po bledzie CLI: daemon mogl juz wykonac operacje.
  if ! recovery_bounded_command 30 2 /usr/bin/docker start "$expected" >/dev/null; then
    state="$(recovery_bounded_command 10 2 /usr/bin/docker inspect -f '{{.State.Status}}' "$expected")" || state=unknown
    printf 'FOD recovery start not confirmed: container=%s state=%s\n' "$expected" "$state" >&2
    return 1
  fi
  state="$(recovery_bounded_command 10 2 /usr/bin/docker inspect -f '{{.State.Status}}' "$expected")" || return 1
  [[ "$state" == running ]] || return 1
  # Stan running nie oznacza jeszcze zdrowego montowania FUSE.
)
