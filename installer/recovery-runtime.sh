#!/bin/bash
# Przygotuj runtime pod kontrola systemd i globalnej blokady instalatora.
# Nie kasuj markera STOP ani nie wymieniaj istniejacego pliku blokady.
recovery_runtime_prepare() (
  [[ $# == 2 && "$EUID" == 0 ]] || return 2
  local parent="$1" key="$2" runtime lock
  [[ "$key" =~ ^[a-f0-9]{16}$ && "$parent" == /* ]] || return 2
  # Katalog nadrzedny musi byc uprzednio zabezpieczony przez wywolujacego.
  [[ -d "$parent" && ! -L "$parent" && "$(stat -c '%u:%g:%a' "$parent")" == 0:0:755 ]] || return 1
  runtime="$parent/$key"
  if [[ ! -e "$runtime" && ! -L "$runtime" ]]; then
    (umask 077; mkdir -- "$runtime") || return 1
  fi
  [[ -d "$runtime" && ! -L "$runtime" && "$(stat -c '%u:%g:%a' "$runtime")" == 0:0:700 ]] || return 1
  lock="$runtime/lifecycle.lock"
  if [[ ! -e "$lock" && ! -L "$lock" ]]; then
    (umask 077; set -C; : >"$lock") || return 1
  fi
  [[ -f "$lock" && ! -L "$lock" && "$(stat -c '%u:%g:%a:%h' "$lock")" == 0:0:600:1 ]] || return 1
  if [[ -e "$runtime/stopping" || -L "$runtime/stopping" ]]; then
    [[ -d "$runtime/stopping" && ! -L "$runtime/stopping" ]] || return 1
  fi
  printf '%s\n' "$runtime"
)
