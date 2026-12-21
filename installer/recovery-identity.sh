#!/bin/bash
# Sprawdz tozsamosc klienta i opcjonalnie wymagaj poprzedniego ID.
# Funkcja zwraca ID tylko po pomyslnej walidacji wszystkich warunkow.
recovery_client_id() {
  local name="$1" target="$2" project="$3" path="$4" fs="$5" expected="${6:-}"
  local id identity env policy
  id="$(docker inspect --type container -f '{{.Id}}' "$name")" || return 1
  [[ "$id" =~ ^[a-f0-9]{64}$ ]] || return 1
  [[ -z "$expected" || "$id" == "$expected" ]] || return 1
  identity="$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}|{{index .Config.Labels "com.docker.compose.project"}}|{{index .Config.Labels "com.docker.compose.service"}}|{{range .Mounts}}{{if eq .Destination "/mnt/fod"}}{{.Source}}{{end}}{{end}}' "$id")" || return 1
  [[ "$identity" == "$target|$project|fod|$path" ]] || return 1
  env="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$id")" || return 1
  grep -Fxq "FOD_FUSE_FSNAME=$fs" <<<"$env" || return 1
  policy="$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$id")" || return 1
  [[ "$policy" == no ]] || return 1
  printf '%s\n' "$id"
}
