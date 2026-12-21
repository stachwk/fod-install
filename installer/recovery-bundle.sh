#!/bin/bash
# Instaluj niezmienny pakiet w uprzednio zweryfikowanym katalogu systemowym.
# Wywoluj pod globalna blokada instalatora. Nie nadpisuj istniejacej wersji.
recovery_bundle() (
  [[ $# == 3 && "$EUID" == 0 ]] || return 2
  local source_dir="$1" parent="$2" action="$3" dest stage= file mode
  local -a files=(client-supervisor.sh recovery-admin.sh recovery-guards.sh recovery-health.sh recovery-identity.sh recovery-loop.sh recovery-policy.sh recovery-postgres.sh recovery-start.sh recovery-stop.sh)
  [[ "$action" == install || "$action" == verify ]] || return 2
  [[ "$parent" == /* && -d "$parent" && ! -L "$parent" && "$(stat -c '%u:%a' "$parent")" == 0:755 ]] || return 1
  dest="$parent/client-supervisor-v1"
  for file in "${files[@]}"; do
    [[ -f "$source_dir/$file" && ! -L "$source_dir/$file" ]] || return 1
  done
  if [[ ! -e "$dest" && ! -L "$dest" && "$action" == install ]]; then
    stage="$(mktemp -d "$parent/.supervisor.XXXXXX")" || return 1
    trap '[[ -z "$stage" ]] || rm -rf -- "$stage"' EXIT
    for file in "${files[@]}"; do
      mode=644
      [[ "$file" != client-supervisor.sh ]] || mode=755
      install -o root -g root -m "$mode" "$source_dir/$file" "$stage/$file" || return 1
    done
    chmod 755 "$stage" || return 1
    mv -T --no-clobber "$stage" "$dest" || return 1
  fi
  [[ -d "$dest" && ! -L "$dest" && "$(stat -c '%u:%a' "$dest")" == 0:755 ]] || return 1
  for file in "${files[@]}"; do
    mode=644
    [[ "$file" != client-supervisor.sh ]] || mode=755
    [[ -f "$dest/$file" && ! -L "$dest/$file" && "$(stat -c '%u:%a' "$dest/$file")" == "0:$mode" ]] || return 1
    cmp -s "$source_dir/$file" "$dest/$file" || return 1
  done
)
