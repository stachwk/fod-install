#!/bin/bash
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
source "$ROOT/installer/recovery-postgres.sh" || exit 1
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
CLIENT="$(printf '%064d' 1)"
PROBE="$(printf '%064d' 2)"
IMAGE="sha256:$(printf '%064d' 3)"
# Symuluj Docker bez uruchamiania kontenerow i bez prawdziwych hasel.
recovery_bounded_command() {
  shift 2
  [[ "$1" == /usr/bin/docker ]] || return 1
  shift
  case "$1" in
    inspect)
      case "$3" in
        '{{.Image}}') printf '%s\n' "${MOCK_IMAGE-$IMAGE}" ;;
        *NetworkSettings*) printf '%s\n' "${MOCK_NETWORK-testnet}" ;;
        *Config.Env*)
          printf '%s\n' FOD_PG_HOST=primary FOD_PG_PORT=5432 FOD_PG_DATABASE=foddbname FOD_PG_USER=foduser
          printf '%s\n' "${MOCK_PASSWORD-FOD_PG_PASSWORD=fake-secret}" ;;
        *) return 1 ;;
      esac ;;
    create)
      [[ "$*" == *"--network testnet"* && "$*" == *"--read-only"* && "$*" == *"--cap-drop ALL"* && "$*" != *fake-secret* ]] || return 1
      touch "$TMP/created"
      printf '%s\n' "$PROBE"
      return "${MOCK_CREATE_RC:-0}" ;;
    start)
      [[ "$3" == "$PROBE" ]] || return 1
      local secret
      IFS= read -r secret || return 1
      [[ "$secret" == fake-secret ]] || return 1
      touch "$TMP/started"
      printf '%s\n' "${MOCK_RESULT-44|3.5.28|false}"
      return "${MOCK_START_RC:-0}" ;;
    ps)
      [[ -f "$TMP/created" ]] || return 0
      printf '%s\n' "${MOCK_FOUND-$PROBE}" ;;
    rm)
      [[ "$3" == "$PROBE" ]] || return 1
      [[ "${MOCK_RM_RC:-0}" == 0 ]] || return 1
      rm -f "$TMP/created" ;;
    *) return 1 ;;
  esac
}
probe() { recovery_postgres_docker_ready "$CLIENT" fod 3.5.28; }
reject() {
  if probe; then echo "FAIL: unexpected acceptance" >&2; return 1; fi
}
probe || exit 1
[[ -f "$TMP/started" && ! -e "$TMP/created" ]] || exit 1
rm -f "$TMP/started"
MOCK_IMAGE=invalid reject || exit 1
MOCK_NETWORK='' reject || exit 1
MOCK_NETWORK=$'testnet\nother' reject || exit 1
MOCK_PASSWORD='' reject || exit 1
MOCK_PASSWORD=$'FOD_PG_PASSWORD=fake-secret\nFOD_PG_PASSWORD=duplicate' reject || exit 1
[[ ! -e "$TMP/created" && ! -e "$TMP/started" ]] || exit 1
MOCK_CREATE_RC=124 reject || exit 1
[[ ! -e "$TMP/created" && ! -e "$TMP/started" ]] || exit 1
MOCK_START_RC=124 reject || exit 1
[[ ! -e "$TMP/created" ]] || exit 1
MOCK_RESULT='44|3.5.28|true' reject || exit 1
MOCK_RESULT='45|3.5.28|false' reject || exit 1
[[ ! -e "$TMP/created" ]] || exit 1
MOCK_RM_RC=1 reject || exit 1
[[ -e "$TMP/created" ]] || exit 1
rm -f "$TMP/created"
MOCK_FOUND="$CLIENT" reject || exit 1
[[ -e "$TMP/created" ]] || exit 1
echo "OK recovery Docker PostgreSQL fault cases"
