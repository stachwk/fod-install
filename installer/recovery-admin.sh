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
