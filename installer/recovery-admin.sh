#!/bin/bash
# Blokada cyklu zycia jest niezalezna od blokady sesji FUSE.
# Katalog runtime musi byc chroniony przez root i przypisany do jednej uslugi.
# Nie usuwaj pliku blokady podczas pracy supervisora.
recovery_admin_start() (
  [[ $# == 5 ]] || return 2
  local runtime="$1"
  shift
  [[ "$runtime" == /* && -d "$runtime" && ! -L "$runtime" ]] || return 1
  [[ "$(stat -c '%u:%a' "$runtime")" == "$(id -u):700" ]] || return 1
  [[ -f "$runtime/lifecycle.lock" && ! -L "$runtime/lifecycle.lock" ]] || return 1
  exec 7<"$runtime/lifecycle.lock" || return 1
  flock -n 7 || return 1
  [[ ! -e "$runtime/stopping" && ! -L "$runtime/stopping" ]] || return 1
  recovery_start_checked "$@"
)

# Zapisz zadanie stop przed oczekiwaniem na zakonczenie rozpoczetego startu.
# Po sukcesie wywolujacy musi zatrzymac klienta i potwierdzic jego stan.
# Marker pozostaje do nastepnego jawnego uruchomienia uslugi.
recovery_admin_cancel() (
  [[ $# == 1 ]] || return 2
  local runtime="$1"
  [[ "$runtime" == /* && -d "$runtime" && ! -L "$runtime" ]] || return 1
  [[ "$(stat -c '%u:%a' "$runtime")" == "$(id -u):700" ]] || return 1
  [[ -f "$runtime/lifecycle.lock" && ! -L "$runtime/lifecycle.lock" ]] || return 1
  mkdir -- "$runtime/stopping" 2>/dev/null || [[ -d "$runtime/stopping" && ! -L "$runtime/stopping" ]] || return 1
  exec 7<"$runtime/lifecycle.lock" || return 1
  flock -w 120 7 || return 1
)

# Tylko jawny start uslugi, po zakonczeniu poprzedniego zadania systemd.
# Wywolujacy musi zapewnic serializacje z administracyjnym STOP.
recovery_admin_begin() (
  [[ $# == 5 && "$EUID" == 0 ]] || return 2
  local runtime="$1" expected="$2" lock="$3" schema="$4" version="$5"
  # Stan created jest dozwolony tylko przy jawnym uruchomieniu.
  local recovery_allow_created=1
  [[ "$runtime" == /* && -d "$runtime" && ! -L "$runtime" && "$(stat -c '%u:%a' "$runtime")" == 0:700 ]] || return 1
  [[ -f "$runtime/lifecycle.lock" && ! -L "$runtime/lifecycle.lock" && "$(stat -c '%u:%a:%h' "$runtime/lifecycle.lock")" == 0:600:1 ]] || return 1
  exec 7<"$runtime/lifecycle.lock" || return 1
  flock -n 7 || return 1
  # Zachowaj marker az do potwierdzenia gotowosci poprzedniej sesji.
  verify_client_recovery_ready "$lock" "$expected" || return 1
  if [[ -e "$runtime/stopping" || -L "$runtime/stopping" ]]; then
    [[ -d "$runtime/stopping" && ! -L "$runtime/stopping" ]] || return 1
    rmdir -- "$runtime/stopping" || return 1
  fi
  if ! recovery_start_checked "$expected" "$lock" "$schema" "$version"; then
    mkdir -- "$runtime/stopping" 2>/dev/null || :
    return 1
  fi
)
