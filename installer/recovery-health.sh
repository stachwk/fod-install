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
