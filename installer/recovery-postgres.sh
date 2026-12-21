#!/bin/bash
# Waliduj pojedynczy wynik zapytania o schemat, bez polaczenia z baza.
recovery_schema_compatible() {
  [[ $# == 2 ]] || return 2
  local result="$1" version="$2" minimum first
  local pattern='^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$'
  [[ "$version" =~ $pattern ]] || return 2
  [[ "$result" =~ ^44\|([^\|]+)\|false$ ]] || return 1
  minimum="${BASH_REMATCH[1]}"
  [[ "$minimum" =~ $pattern ]] || return 1
  # Porownanie numeryczne wersji, niezalezne od ustawien regionalnych.
  first="$(printf '%s\n%s\n' "$minimum" "$version" | LC_ALL=C sort -V | head -n1)" || return 1
  [[ "$first" == "$minimum" ]]
}
