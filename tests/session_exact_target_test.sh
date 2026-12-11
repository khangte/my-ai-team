#!/usr/bin/env bash
# SESSION=team1이 team1-work를 접두사로 잘못 잡아 종료하지 않는지 확인한다(전용 tmux 소켓).
set -euo pipefail
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$repo_dir/tests/lib.sh"
load_functions replace_existing_session
d="$(mktemp -d)"
sock="$d/s"
tmux() { command tmux -S "$sock" -f /dev/null "$@"; }
trap 'command tmux -S "$sock" kill-server 2>/dev/null || true; rm -rf "$d"' EXIT
GREEN='' RED='' NC=''
SESSION=team1
tmux new-session -d -s team1-work
replace_existing_session >/dev/null
tmux has-session -t '=team1-work'
tmux new-session -d -s team1
replace_existing_session >/dev/null
! tmux has-session -t '=team1' 2>/dev/null
tmux has-session -t '=team1-work'
echo OK
