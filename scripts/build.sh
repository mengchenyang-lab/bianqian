#!/bin/zsh
set -eu
exec "$(dirname "$0")/build-desktop.sh" "$@"
