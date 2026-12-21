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

# Monitoruj zdrowie podczas pracy; restartuj tylko po potwierdzonym exit.
recovery_supervise() {
  [[ $# == 1 && "$1" =~ ^[a-f0-9]{64}$ ]] || return 2
  local id="$1" attempts=0 stable=0 sample state started generation= previous= previous_boot= clock now boot
  local hook
  for hook in recovery_ready recovery_start recovery_health_sample recovery_clock_sample recovery_stable_step; do
    declare -F "$hook" >/dev/null || return 2
  done
  while :; do
    sample="$(recovery_health_sample "$id")" || return 1
    state="${sample%%|*}"
    started="${sample#*|}"
    [[ "$started" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z$ ]] || return 1
    [[ -z "$generation" || "$generation" == "$started" ]] || return 1
    generation="$started"
    case "$state" in
      exited)
        attempts="$(recovery_next_attempt "$attempts" 0)" || return 1
        recovery_delay || return 1
        recovery_ready "$id" || return 1
        recovery_start "$id" || return 1
        # Nowe uruchomienie musi miec nowy StartedAt.
        sample="$(recovery_health_sample "$id")" || return 1
        started="${sample#*|}"
        [[ "$started" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z$ && "$started" != "$generation" ]] || return 1
        generation="$started"
        stable=0 previous= previous_boot=
        ;;
      healthy)
        clock="$(recovery_clock_sample)" || return 1
        [[ "$clock" =~ ^([0-9]{1,15})\ ([0-9]{1,15})$ ]] || return 1
        now="${BASH_REMATCH[1]}" boot="${BASH_REMATCH[2]}"
        if [[ -n "$previous" ]]; then
          stable="$(recovery_stable_step "$previous" "$previous_boot" "$now" "$boot" "$stable" 1)" || return 1
        fi
        previous="$now" previous_boot="$boot"
        if (( stable >= 300000 )); then attempts=0; fi
        recovery_delay || return 1
        ;;
      unhealthy)
        stable=0 previous= previous_boot=
        recovery_delay || return 1
        ;;
      *) return 1 ;;
    esac
  done
}
