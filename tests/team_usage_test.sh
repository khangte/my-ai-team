#!/bin/bash
# lib/team-usage.py: 이벤트 시각 구간, 메시지 ID별 마지막 사용량(자식 포함), 기록된 세션 ID만 집계(다른 세션, 경로 제외),
# Codex 누적값 차감과 자식 구분, Task 구간 집계와 예산 경고를 검사한다.
set -euo pipefail
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
U="$repo_dir/lib/team-usage.py"

proj="$t/proj"; mkdir -p "$proj"; git -C "$proj" init -q -b main
key="$(realpath "$proj" | sed 's/[^A-Za-z0-9]/-/g')"
# 팀이 기록한 세션 ID(s1)만 센다. 같은 폴더의 기록 안 된 세션(s2)과 이름이 겹치는 형제 경로는 뺀다.
root="$t/claude"; lead="$root/$key"; mkdir -p "$lead/s1/subagents" "$lead/s2/subagents" "$root/$key-other" "$proj/.team/_runtime"
printf 's1\n' > "$proj/.team/_runtime/claude-sessions"
msg() { # <id> <시각> <출력> [cwd]
    printf '{"timestamp":"%s","cwd":"%s","message":{"id":"%s","usage":{"input_tokens":1,"cache_read_input_tokens":2,"cache_creation_input_tokens":3,"output_tokens":%s}}}\n' \
        "$2" "${4:-$proj}" "$1" "$3"
}
{
    msg old 2026-01-01T00:00:00Z 100               # 구간 전 메시지
    msg m1 2026-01-01T01:00:00Z 5                  # 스트리밍 중간값
    msg m1 2026-01-01T01:00:01Z 15                 # 같은 메시지의 최종값
    msg x1 2026-01-01T01:00:02Z 7 /elsewhere       # 다른 프로젝트 cwd
} > "$lead/s1.jsonl"
{ msg c1 2026-01-01T01:00:03Z 4; msg c1 2026-01-01T01:00:04Z 9; } > "$lead/s1/subagents/agent-a.jsonl"
msg z1 2026-01-01T01:00:05Z 50 > "$root/$key-other/s.jsonl"   # 이름이 겹치는 형제 경로
msg z2 2026-01-01T01:00:06Z 60 > "$lead/s2.jsonl"             # 기록 안 된 세션
msg z3 2026-01-01T01:00:07Z 70 > "$lead/s2/subagents/agent-z.jsonl"
since="$(date -d 2026-01-01T00:30:00Z +%s)"; until="$(date -d 2026-01-01T02:00:00Z +%s)"

codex="$proj/.team/codex/.codex-home/sessions/2026"; mkdir -p "$codex"
tc() { printf '{"timestamp":"%s","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":%s,"cached_input_tokens":%s,"output_tokens":%s,"reasoning_output_tokens":%s}}}}\n' "$@"; }
{
    printf '{"timestamp":"2026-01-01T00:00:00Z","type":"session_meta","payload":{"thread_source":"user"}}\n'
    tc 2026-01-01T00:10:00Z 1000 400 100 50     # 구간 전 누적(이어받은 세션)
    tc 2026-01-01T01:10:00Z 1100 440 150 70
    tc 2026-01-01T03:00:00Z 9999 0 9999 0       # 구간 뒤
} > "$codex/parent.jsonl"
{
    printf '{"timestamp":"2026-01-01T01:00:00Z","type":"session_meta","payload":{"thread_source":"subagent"}}\n'
    tc 2026-01-01T01:20:00Z 300 100 20 5
} > "$codex/child.jsonl"

# ① 구간, 메시지 ID별 마지막 값, 자식 분리, 다른 실행 제외.
python3 -I -B "$U" collect "$proj" "$since" "$until" --claude-root "$root" > "$t/out.json"
python3 -I -B - "$t/out.json" <<'PY' || fail "① 집계: $(cat "$t/out.json")"
import json, sys
u = json.load(open(sys.argv[1]))
c, x = u["claude"], u["codex"]
assert c["parent"] == {"fresh_input": 1, "cache_read": 2, "cache_write": 3, "output": 15}, c
assert c["children"] == {"fresh_input": 1, "cache_read": 2, "cache_write": 3, "output": 9}, c
assert c["files"] == 2 and c["child_files"] == 1, c
assert x["parent"] == {"input": 60, "cached_input": 40, "output": 50, "reasoning_in_output": 20}, x
assert x["children"] == {"input": 200, "cached_input": 100, "output": 20, "reasoning_in_output": 5}, x
assert x["files"] == 2 and x["child_files"] == 1, x
PY

# 세션 기록이 없으면 Claude는 세지 않는다.
mv "$proj/.team/_runtime/claude-sessions" "$t/sessions.bak"
python3 -I -B "$U" collect "$proj" "$since" "$until" --claude-root "$root" | python3 -I -B -c 'import json,sys; c=json.load(sys.stdin)["claude"]; assert c["files"] == 0 and c["parent"]["output"] == 0, c' || fail '① 세션 기록 없이 Claude를 셈'
mv "$t/sessions.bak" "$proj/.team/_runtime/claude-sessions"

# ② Task 구간: snapshot start 시각부터 센다. 예산 80% 이상은 경고, 넘으면 종료 코드 3.
common="$(git -C "$proj" rev-parse --path-format=absolute --git-common-dir)/team-approvals"; mkdir -p "$common"
task_meta() { printf '{"task":"U1","kinds":["small"],"required":["review"],"held":null,"budget":%s,"log":[{"action":"start","by":"claude","time":"2026-01-01T00:30:00+00:00","detail":"small"}]}' "$1" > "$common/U1.task.json"; }
# 부모 Claude 21 + 자식 15 + Codex 부모 150 + 자식 320 = 506 (구간 뒤 Codex 9999 누적값은 아직 미래가 아니므로 이 시험에서는 지운다)
sed -i '$d' "$codex/parent.jsonl"
task_meta 1000; python3 -I -B "$U" task "$proj" U1 --claude-root "$root" > "$t/task.out" || fail "② 예산 안: $(cat "$t/task.out")"
grep -q '전체 506 / 예산 1000' "$t/task.out" && ! grep -q '경고' "$t/task.out" || fail "② 집계: $(cat "$t/task.out")"
grep -q 'claude 자식: 합 15' "$t/task.out" && grep -q 'codex 부모: 합 150' "$t/task.out" || fail "② 부모 자식 분리: $(cat "$t/task.out")"
task_meta 600; python3 -I -B "$U" task "$proj" U1 --claude-root "$root" > "$t/task.out" || fail '② 80% 경고에서 실패 종료'
grep -q '경고: 예산의 80%' "$t/task.out" || fail "② 경고 없음: $(cat "$t/task.out")"
task_meta 500; rc=0; python3 -I -B "$U" task "$proj" U1 --claude-root "$root" > "$t/task.out" || rc=$?
[ "$rc" = 3 ] && grep -q '초과' "$t/task.out" || fail "② 초과 미검출 rc=$rc: $(cat "$t/task.out")"
python3 -I -B "$U" task "$proj" NOPE --claude-root "$root" > /dev/null 2>&1 && fail '② 없는 Task가 통과'

# ④ 지금보다 뒤 시각의 기록(시계가 앞선 기록)은 Task 사용량에 넣지 않는다. 잘못된 예산은 통과로 보지 않는다.
msg f1 2099-01-01T00:00:00Z 777 >> "$lead/s1.jsonl"
tc 2099-01-01T00:00:00Z 99999 0 99999 0 >> "$codex/parent.jsonl"
task_meta 1000; python3 -I -B "$U" task "$proj" U1 --claude-root "$root" > "$t/task.out" || fail "④ 미래 기록으로 실패: $(cat "$t/task.out")"
grep -q '전체 506 / 예산 1000' "$t/task.out" || fail "④ 미래 기록이 섞임: $(cat "$t/task.out")"
for bad in -5 0 '"x"'; do
    task_meta "$bad"; rc=0; python3 -I -B "$U" task "$proj" U1 --claude-root "$root" > "$t/task.out" 2>&1 || rc=$?
    [ "$rc" = 2 ] && grep -q '예산 값이 잘못됐다' "$t/task.out" || fail "④ 잘못된 예산 $bad rc=$rc: $(cat "$t/task.out")"
done

# ③ snapshot start --budget은 처음 값을 유지한다.
( cd "$proj" && unset TMUX_PANE
  "$repo_dir/bin/snapshot" start --task B1 --kind small --budget 1000 > /dev/null
  "$repo_dir/bin/snapshot" start --task B1 --kind planned --budget 99999 > /dev/null )
python3 -I -B -c 'import json,sys; assert json.load(open(sys.argv[1]))["budget"] == 1000' "$common/B1.task.json" || fail '③ 예산이 늘어남'
[ ! -d "$repo_dir/lib/__pycache__" ] || fail 'lib에 __pycache__가 생김'
echo 'PASS: team_usage_test'
