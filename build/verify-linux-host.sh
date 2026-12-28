#!/bin/sh
# platform: host-agnostic
#   usage: verify-linux-host.sh PREFIX | --siblings ROOT -- read ELF metadata without executing the tools
set -eu
[ $# -eq 1 ] || { [ $# -eq 2 ] && [ "$1" = --siblings ]; } || { echo 'usage: verify-linux-host.sh PREFIX | --siblings ROOT' >&2; exit 2; }
exec python3 "$(dirname "$0")/linux/verify-host.py" "$@"
