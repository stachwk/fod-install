#!/usr/bin/env bash
# Polityka kolejnych prob odzyskiwania, bez operacji Docker i systemd.
# Licznik dotyczy jednego cyklu pracy supervisora.
recovery_next_attempt() {
  local attempts="$1" uptime="$2"
  [[ "$attempts" =~ ^[0-5]$ && "$uptime" =~ ^(0|[1-9][0-9]{0,8})$ ]] || return 2
  # Stabilna praca rozpoczyna nowy budzet prob.
  if (( uptime >= 300 )); then
    attempts=0
  fi
  # Po pieciu probach wymagaj interwencji administratora.
  (( attempts < 5 )) || return 1
  printf '%s\n' "$((attempts + 1))"
}

# SECONDS w Bash nie gwarantuje zegara monotonicznego.
# Python udostepnia CLOCK_MONOTONIC, ktory na Linux nie liczy suspend.
recovery_monotonic_seconds() {
  python3 -c 'import time; print(time.clock_gettime_ns(time.CLOCK_MONOTONIC) // 1000000000)'
}

# Nie odnawiaj budzetu przy blednym lub cofajacym sie pomiarze.
recovery_elapsed_seconds() {
  local start="$1" end="$2"
  [[ "$start" =~ ^(0|[1-9][0-9]{0,8})$ && "$end" =~ ^(0|[1-9][0-9]{0,8})$ ]] || return 2
  (( end >= start )) || return 2
  printf '%s\n' "$((end - start))"
}

# Odstep przed kolejna proba; przerwanie sleep musi zatrzymac probe.
recovery_delay() {
  sleep 5
}
