#!/bin/bash
# Pobierz oba zegary w jednym procesie; jednostka to milisekunda.
recovery_clock_sample() {
  /usr/bin/python3 -I -c 'import time; print(time.clock_gettime_ns(time.CLOCK_MONOTONIC)//1000000, time.clock_gettime_ns(time.CLOCK_BOOTTIME)//1000000)'
}

# Zliczaj tylko kolejne zdrowe probki tej samej instancji klienta.
# Maksymalny odstep 10 s, tolerancja roznicy zegarow 100 ms.
# Wynik to potwierdzony czas w ms, ograniczony do 300 s.
recovery_stable_step() {
  [[ $# == 6 ]] || return 2
  local previous="$1" previous_boot="$2" now="$3" now_boot="$4" stable="$5" healthy="$6" v dm db
  for v in "$previous" "$previous_boot" "$now" "$now_boot" "$stable"; do
    [[ "$v" =~ ^(0|[1-9][0-9]{0,14})$ ]] || return 2
  done
  [[ "$healthy" == 0 || "$healthy" == 1 ]] || return 2
  (( stable <= 300000 )) || return 2
  dm=$((now-previous))
  db=$((now_boot-previous_boot))
  if (( healthy == 0 || dm <= 0 || dm > 10000 || db <= 0 || db-dm > 100 || dm-db > 100 )); then
    echo 0
    return 0
  fi
  stable=$((stable+dm))
  (( stable <= 300000 )) || stable=300000
  printf '%s\n' "$stable"
}

# Zwroc stan i identyfikator uruchomienia; nie uznawaj bledu Docker za exit.
# mount_state musi sprawdzac oczekiwany punkt montowania i zrodlo FUSE.
recovery_health_sample() (
  [[ $# == 1 && "$1" =~ ^[a-f0-9]{64}$ ]] || return 2
  local expected="$1" raw actual state health started extra layer
  raw="$(recovery_bounded_command 5 2 /usr/bin/docker inspect --type container -f '{{.Id}}|{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}|{{.State.StartedAt}}' "$expected")" || return 1
  [[ "$raw" != *$'\n'* ]] || return 1
  IFS='|' read -r actual state health started extra <<<"$raw"
  [[ "$actual" == "$expected" && -z "$extra" && "$started" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z$ ]] || return 1
  case "$state" in
    exited) printf 'exited|%s\n' "$started" ;;
    running)
      case "$health" in
        healthy)
          layer="$(mount_state)" || return 1
          case "$layer" in
            fuse) printf 'healthy|%s\n' "$started" ;;
            bind) printf 'unhealthy|%s\n' "$started" ;;
            *) return 1 ;;
          esac ;;
        starting|unhealthy|none) printf 'unhealthy|%s\n' "$started" ;;
        *) return 1 ;;
      esac ;;
    *) return 1 ;;
  esac
)
