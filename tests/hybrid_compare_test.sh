#!/bin/bash
# bench/hybrid-compare.sh: 쌍별 실행 순서 교차, 격리 복제본과 비공개 tmux, 채점, 원장 집계, 시간 초과,
# 거짓 성공(미승인, 미커밋, 보류) 배제, 소요 시간, 재전송과 Codex 추론 토큰 집계를 대역 기동으로 검사한다.
set -euo pipefail
unset TMUX   # 실행 중인 팀 파인에서 돌려도 바깥 tmux 서버를 건드리지 않는다
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
t="$(mktemp -d)"
cleanup() { for s in "$t"/out*/runs/*/tmux; do env -u TMUX TMUX_TMPDIR="$s" tmux kill-server 2>/dev/null || true; done; rm -rf "$t"; }
trap cleanup EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
command -v tmux > /dev/null || { echo 'SKIP: tmux 없음'; exit 0; }

mkdir "$t/target"; cd "$t/target"
git init -q -b main . && git config user.email t@t && git config user.name t
printf 'bug\n' > a.txt; git add . && git commit -qm init
printf 'Task ID B1. Fix a.txt so that it contains fixed.\n' > "$t/task.md"
grade='grep -qx fixed a.txt'

# 기동 대역: 비공개 서버에 세션을 만들고, 0번 파인의 셸이 지시 한 줄을 읽어 수정, 커밋, 완료 표시를 한다.
cat > "$t/setup" <<'SH'
#!/bin/bash
proj="$1"; session="$(sed -n 's/^SESSION=//p' "$proj/team/members.conf")"
mode="$(sed -n 's/^MODE=//p' "$proj/team/members.conf")"; [ -n "$mode" ] || mode=six
[ "${TMUX:-}" = "" ] || { echo "TMUX 상속" >&2; exit 1; }
printf '%s\n' "$TMUX_TMPDIR" > "$proj/../socket-used"
# FAKE_SKIP: approve(승인 없이 커밋), commit(승인만 하고 커밋 안 함), hold(승인과 커밋 뒤 보류).
cat > "$proj/../lead.sh" <<LEAD
read -r line
[ -n "\${FAKE_HANG:-}" ] && sleep 600
snap="$SNAPSHOT_BIN"
cd "$proj" && printf 'fixed\n' > a.txt
"\$snap" start --task B1 --kind small > /dev/null
[ "\$FAKE_SKIP" = approve ] || "\$snap" record --task B1 --stage review --expect "\$("\$snap" id a.txt)" a.txt > /dev/null
[ "\$FAKE_SKIP" = commit ] || git commit -qam fix
[ "\$FAKE_SKIP" != hold ] || "\$snap" hold --task B1 --reason blocked > /dev/null
mkdir -p "$SAY_BUSY_DIR" .team/code-reviewer/.codex-home/sessions
printf '{"event":"submitted","id":"1"}\n{"event":"submitted","id":"2"}\n{"event":"queued","id":"3","retry_of":"f1"}\n{"event":"submitted","id":"3","retry_of":"f1"}\n' >> "$SAY_BUSY_DIR/events.jsonl"
now="\$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"timestamp":"2020-01-01T00:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":900,"cached_input_tokens":0,"output_tokens":900,"reasoning_output_tokens":0}}}}\n' > .team/code-reviewer/.codex-home/sessions/old.jsonl
printf '{"timestamp":"%s","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"cached_input_tokens":40,"output_tokens":50,"reasoning_output_tokens":30}}}}\n' "\$now" > .team/code-reviewer/.codex-home/sessions/r.jsonl
done_file="\${line##*touch }"; touch "\$done_file"
echo "mode=$mode"
sleep 600
LEAD
tmux new-session -d -s "$session" -x 200 -y 50 "FAKE_HANG=${FAKE_HANG:-} FAKE_SKIP=${FAKE_SKIP:-} bash $proj/../lead.sh"
tmux set-option -p -t "$session:0.0" @role team-lead
SH
chmod +x "$t/setup"
export BENCH_SETUP_CMD="$t/setup" BENCH_POLL=1 SNAPSHOT_BIN="$repo_dir/bin/snapshot"
cmp_run() { "$repo_dir/bench/hybrid-compare.sh" --target "$t/target" --task "$t/task.md" --grade "$grade" "$@"; }

# ① 드라이런은 쌍마다 순서를 바꾼 실행 계획만 출력한다.
plan="$(cmp_run --out "$t/out0" --pairs 2 --dry-run | cut -d' ' -f1 | tr '\n' ' ')"
[ "$plan" = 'p1-team p1-hybrid p2-hybrid p2-team ' ] || fail "① 실행 순서: $plan"
[ ! -s "$t/out0/results.jsonl" ] || fail '① 드라이런이 결과를 남김'

# ② 두 쌍을 실행하면 실행마다 복제본, 비공개 소켓, 결과 행이 생기고 대상 저장소는 그대로다.
target_head="$(git -C "$t/target" rev-parse HEAD)"
# 확인 간격을 길게 둬도 소요 시간은 완료 표시 시각으로 잰다.
BENCH_POLL=3 cmp_run --out "$t/out" --pairs 2 --timeout 60 > "$t/log" 2>&1 || fail "② 실행 실패: $(cat "$t/log")"
[ "$(wc -l < "$t/out/results.jsonl")" = 4 ] || fail "② 결과 행 수: $(cat "$t/out/results.jsonl")"
python3 -I - "$t/out/results.jsonl" <<'PY' || fail "② 결과 내용: $(cat "$t/out/results.jsonl")"
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1])]
assert [r["id"] for r in rows] == ["p1-team", "p1-hybrid", "p2-hybrid", "p2-team"], rows
for r in rows:
    assert r["status"] == "completed" and r["success"] and r["grade_exit"] == 0 and r["commits"] == 1, r
    assert r["approved"] and r["clean"] and r["task_id"] == "B1", r
    assert r["messages"] == 3 and r["retries"] == 1 and r["queued"] == 1, r
    assert r["wall_s"] < 2.5, r
    # 실행 구간 밖(2020년) 누적값은 세지 않는다.
    assert r["usage"]["codex"]["parent"] == {"input": 60, "cached_input": 40, "output": 50, "reasoning_in_output": 30}, r
    assert r["usage"]["codex"]["files"] == 1, r
PY
for id in p1-team p1-hybrid p2-hybrid p2-team; do
    d="$t/out/runs/$id"
    [ "$(cat "$d/socket-used")" = "$d/tmux" ] || fail "② $id 비공개 소켓을 쓰지 않음"
    env -u TMUX TMUX_TMPDIR="$d/tmux" tmux has-session 2>/dev/null && fail "② $id tmux 서버가 남음"
    case "$id" in *hybrid) want=MODE=hybrid ;; *) want='' ;; esac
    [ "$(grep -x 'MODE=hybrid' "$d/project/team/members.conf" || true)" = "$want" ] || fail "② $id 구성 불일치"
    grep -q "^=== 0 team-lead" "$d/panes.txt" || fail "② $id 파인 화면 기록 없음"
done
[ "$(git -C "$t/target" rev-parse HEAD)" = "$target_head" ] && [ "$(cat "$t/target/a.txt")" = bug ] || fail '② 대상 저장소가 바뀜'
grep -q '| hybrid | 2 | 2 |' "$t/out/summary.md" && grep -q '| team | 2 | 2 |' "$t/out/summary.md" || fail "② 요약: $(cat "$t/out/summary.md")"
# Codex 토큰은 새 입력 60, 캐시 입력 40, 출력 50(추론 30 포함)의 합 150이다.
grep -qE '^\| team \| 2 \| 2 \| .* \| 150(\.0)? \|$' "$t/out/summary.md" || fail "② Codex 추론 토큰 중복: $(cat "$t/out/summary.md")"

# ④-2 같은 결과 디렉터리에 다시 실행하면 이전 결과를 previous/로 옮겨 보존한다.
before="$(sha256sum < "$t/out/results.jsonl")"
cmp_run --out "$t/out" --pairs 1 --timeout 60 > /dev/null 2>&1 || fail '④-2 재실행 실패'
kept=("$t"/out/previous/*/results.jsonl)
[ "${#kept[@]}" = 1 ] && [ "$(sha256sum < "${kept[0]}")" = "$before" ] || fail '④-2 이전 결과가 보존되지 않음'
[ -d "$(dirname "${kept[0]}")/runs/p2-team" ] || fail '④-2 이전 실행 디렉터리가 보존되지 않음'
[ "$(wc -l < "$t/out/results.jsonl")" = 2 ] || fail '④-2 새 결과 행 수'

# ⑤ 채점이 통과해도 승인 없는 커밋, 커밋 안 한 변경, 보류된 작업은 성공이 아니다.
for skip in approve commit hold; do
    FAKE_SKIP=$skip cmp_run --out "$t/out-$skip" --pairs 1 --timeout 60 > /dev/null 2>&1 || fail "⑤ $skip 실행 실패"
    python3 -I - "$t/out-$skip/results.jsonl" "$skip" <<'PY' || fail "⑤ $skip 거짓 성공: $(cat "$t/out-$skip/results.jsonl")"
import json, sys
skip = sys.argv[2]
for r in (json.loads(l) for l in open(sys.argv[1])):
    assert r["status"] == "completed" and r["grade_exit"] == 0 and not r["success"], r
    assert {"approve": not r["approved"], "commit": r["commits"] == 0 and not r["clean"], "hold": r["held_tasks"] == 1}[skip], r
PY
done

# ③ 완료 표시가 없으면 시간 초과로 실패에 넣고, 채점도 실패로 남긴다.
FAKE_HANG=1 cmp_run --out "$t/out2" --pairs 1 --timeout 2 > /dev/null 2>&1 || fail '③ 시간 초과에서 스크립트가 실패함'
python3 -I -c 'import json,sys; rows=[json.loads(l) for l in open(sys.argv[1])]; assert all(r["status"]=="timeout" and not r["success"] for r in rows), rows' \
    "$t/out2/results.jsonl" || fail "③ 시간 초과 결과: $(cat "$t/out2/results.jsonl")"

# ④ 필수 인자와 구성 검사.
cmp_run --out "$t/out3" --hybrid-conf "$repo_dir/team/members.conf" > /dev/null 2>&1 && fail '④ MODE=hybrid 없는 하이브리드 구성을 받아들임'
cmp_run > /dev/null 2>&1 && fail '④ --out 없이 실행됨'
echo 'PASS: hybrid_compare_test'
