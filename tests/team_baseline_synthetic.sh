#!/bin/bash
# 격리 합성 기준선: 비공개 tmux 서버에 가짜 에이전트 파인을 띄우고 bin/say로 유휴 전송 표본을 만든다.
# 실모델·운영 tmux 서버·운영 상태 디렉터리를 쓰지 않는다. CI에서 돌지 않도록 이름에 _test를 붙이지 않는다.
#
# 사용법: tests/team_baseline_synthetic.sh [역할당 전송 수(기본 25)]
#   역할 4개(Claude 2 · Codex 2) × 전송 수만큼 유휴 전송하고 요약 경로를 출력한다.
#   실행 디렉터리는 남겨 두므로 확인 뒤 직접 지운다.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tool="$repo_dir/lib/team-baseline.py"

if [ "${1:-}" = --agent ]; then
    # 가짜 에이전트: 입력 한 줄을 한 턴으로 보고 훅 JSON만 만든다. 본문은 앞의 식별 접두사까지만 넘긴다.
    role="$2" provider="$3" run="$4" busy_dir="$5"
    pane="$(tmux display-message -p -t "$TMUX_PANE" '#{session_id}:#{pane_id}')"
    key="${pane//[^0-9A-Za-z]/_}"
    sid="syn-$role-$(od -An -tx1 -N4 /dev/urandom | tr -d ' \n')"
    hook() { python3 -I "$tool" hook "$run" "$role" "$provider" "$pane"; }
    printf '{"hook_event_name":"SessionStart","session_id":"%s","source":"startup"}' "$sid" | hook
    n=0
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        n=$((n + 1)); turn="$sid-t$n"
        turn_json=""; [ "$provider" = codex ] && turn_json=",\"turn_id\":\"$turn\""
        printf '{"hook_event_name":"UserPromptSubmit","session_id":"%s"%s,"prompt":"%s"}' "$sid" "$turn_json" "${line:0:76}" | hook
        sleep "0.$((RANDOM % 3 + 1))"
        if [ "$provider" = codex ]; then
            printf '{"hook_event_name":"PostModelRequest","session_id":"%s"%s,"model":"fake-agent","status":"completed","token_usage":{"input_tokens":%d,"cached_input_tokens":%d,"output_tokens":%d}}' \
                "$sid" "$turn_json" $((1000 + n)) 512 $((10 + n % 7)) | hook
        fi
        printf '{"hook_event_name":"Stop","session_id":"%s"%s}' "$sid" "$turn_json" | hook
        rm -f "$busy_dir/$key"
    done
    exit 0
fi

per_role="${1:-25}"
case "$per_role" in ''|*[!0-9]*) echo '사용법: team_baseline_synthetic.sh [역할당 전송 수]' >&2; exit 2 ;; esac
command -v tmux >/dev/null || { echo 'tmux 필요' >&2; exit 2; }

run="$(mktemp -d)"; chmod 700 "$run"
mkdir -m 700 "$run/project" "$run/tmux" "$run/busy" "$run/say" "$run/queue"
# 운영 서버에 붙지 않도록 상속된 tmux 연결 정보를 지우고 실행 디렉터리 아래 소켓만 쓴다.
unset TMUX TMUX_PANE
export TMUX_TMPDIR="$run/tmux" TEAM_BASELINE_DIR="$run" SAY_BUSY_DIR="$run/busy" SAY_REPORT_DIR="$run/say" SAY_QUEUE_DIR="$run/queue"
session=blsyn
roles=(lead:claude architect:codex backend:claude reviewer:codex)
python3 -I - "$run" "$session" "$(git -C "$repo_dir" rev-parse --short HEAD)" "${roles[@]}" <<'PY'
import json, os, sys
run, session, rev, *roles = sys.argv[1:]
spec = {"kind": "synthetic", "revision": rev, "project": f"{run}/project", "session_name": session,
        "tmux_socket": f"{run}/tmux/tmux-{os.getuid()}/default",
        "roles": [{"role": r.split(":")[0], "provider": r.split(":")[1], "cli_version": "fake", "model": "fake-agent",
                   "effort": "none", "auth_mode": "none"} for r in roles]}
fd = os.open(f"{run}/run.json", os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
os.write(fd, json.dumps(spec).encode()); os.close(fd)
PY
record() { python3 -I "$tool" record "$run" "$@"; }
cleanup() { tmux kill-server 2>/dev/null || true; }
trap cleanup EXIT

record setup_started
record preflight_finished outcome=ok
tmux new-session -d -s "$session" -x 200 -y 50 -c "$run/project"
for i in "${!roles[@]}"; do
    [ "$i" = 0 ] || tmux split-window -t "$session:0" -c "$run/project"
    tmux select-layout -t "$session:0" tiled >/dev/null
done
mapfile -t panes < <(tmux list-panes -t "$session:0" -F '#{pane_index} #{session_id}:#{pane_id}')
for i in "${!roles[@]}"; do
    role="${roles[$i]%%:*}" provider="${roles[$i]#*:}"
    tmux set-option -p -t "$session:0.$i" @role "$role"
    tmux respawn-pane -k -t "$session:0.$i" "bash $(printf %q "$repo_dir/tests/team_baseline_synthetic.sh") --agent $role $provider $(printf %q "$run") $(printf %q "$run/busy")"
    record pane_ready role="$role" provider="$provider" pane_id="${panes[$i]#* }" outcome=ok
done
sleep 1

task="$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')"
record task_started task_id="$task"
send_loop() {
    # 역할 하나에 유휴일 때만 순차 전송한다. busy 표시는 가짜 에이전트의 종료 처리에서 지운다.
    local role="$1" key i
    key="$(tmux display-message -p -t "$session:0.$2" '#{session_id}:#{pane_id}')"; key="${key//[^0-9A-Za-z]/_}"
    for i in $(seq 1 "$per_role"); do
        while [ -e "$run/busy/$key" ]; do sleep 0.05; done
        "$repo_dir/bin/say" "$session:$role" "[baseline:$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n'):$task] synthetic idle sample $i" 2>/dev/null || true
    done
    while [ -e "$run/busy/$key" ]; do sleep 0.05; done
}
pids=()
for i in "${!roles[@]}"; do send_loop "${roles[$i]%%:*}" "$i" & pids+=($!); done
for p in "${pids[@]}"; do wait "$p"; done
sleep 0.5
record task_finished task_id="$task" outcome=collected
(umask 077; python3 -I "$tool" summarize "$run" > "$run/summary.md")
echo "$run/summary.md"
