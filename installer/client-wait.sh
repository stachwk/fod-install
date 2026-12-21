#!/bin/bash
# Nadzoruj konkretny kontener, nie sama nazwe uslugi Compose.
# Uruchamianie i zatrzymywanie pozostaje zadaniem systemd.
set -u
if [[ $# != 5 ]]; then
  echo "Usage: $0 CONTAINER TARGET PROJECT MOUNT FSNAME" >&2
  exit 2
fi
name=$1
target=$2
project=$3
path=$4
fs=$5
id="$(docker inspect --type container -f '{{.Id}}' "$name")" || exit 1
[[ "$id" =~ ^[a-f0-9]{64}$ ]] || exit 1
identity="$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}|{{index .Config.Labels "com.docker.compose.project"}}|{{index .Config.Labels "com.docker.compose.service"}}|{{range .Mounts}}{{if eq .Destination "/mnt/fod"}}{{.Source}}{{end}}{{end}}' "$id")" || exit 1
[[ "$identity" == "$target|$project|fod|$path" ]] || exit 1
env="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$id")" || exit 1
grep -Fxq "FOD_FUSE_FSNAME=$fs" <<<"$env" || exit 1
policy="$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$id")" || exit 1
[[ "$policy" == no ]] || exit 1
# docker wait zwraca kod kontenera na stdout, nie jako kod procesu CLI.
status="$(docker wait "$id")" || exit 1
[[ "$status" =~ ^(0|[1-9][0-9]{0,2})$ ]] || exit 1
(( status <= 255 )) || exit 1
echo "FOD container $id exited with status $status" >&2
exit "$status"
