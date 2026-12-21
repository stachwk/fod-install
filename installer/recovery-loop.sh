#!/bin/bash
# Odczytaj wynik zakonczenia konkretnego kontenera.
# Blad komunikacji Docker nie jest poprawnym zakonczeniem klienta.
recovery_wait_status() {
  local id="$1" status
  [[ "$id" =~ ^[a-f0-9]{64}$ ]] || return 1
  status="$(docker wait "$id")" || return 1
  [[ "$status" =~ ^(0|[1-9][0-9]{0,2})$ ]] || return 1
  (( status <= 255 )) || return 1
  printf '%s\n' "$status"
}

# Petla korzysta z jawnych funkcji integracyjnych.
# Brak kontroli gotowosci lub restartu oznacza odmowe, nie restart.
recovery_supervise() {
  local id="$1" attempts=0 status start end elapsed
  declare -F recovery_ready >/dev/null || return 2
  declare -F recovery_start >/dev/null || return 2
  declare -F recovery_healthy_since >/dev/null || return 2
  while :; do
    status="$(recovery_wait_status "$id")" || return 1
    echo "FOD container $id exited with status $status" >&2
    # Czas stabilnej pracy musi pochodzic z kontroli zdrowia klienta.
    start="$(recovery_healthy_since "$id")" || return 1
    end="$(recovery_monotonic_seconds)" || return 1
    elapsed=0
    if [[ -n "$start" ]]; then
      elapsed="$(recovery_elapsed_seconds "$start" "$end")" || return 1
    fi
    attempts="$(recovery_next_attempt "$attempts" "$elapsed")" || return 1
    recovery_delay || return 1
    recovery_ready "$id" || return 1
    recovery_start "$id" || return 1
  done
}
