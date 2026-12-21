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
