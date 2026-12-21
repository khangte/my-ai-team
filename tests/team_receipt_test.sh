#!/usr/bin/env bash
# say 수신 확인(lib/team-receipt.py)과 team status 수신 상태, team retry 재제출 중복 방지를 검증한다.
# 격리 경계: 전용 tmux 소켓(TMUX_TMPDIR)·임시 HOME·임시 프로젝트. 파인은 cat이 입력을 파일로 받는 대역이다.
set -uo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
# 긴 경로는 tmux 소켓 이름 제한에 걸리므로 짧은 임시 디렉터리를 쓴다.
t="$(mktemp -d /tmp/trc.XXXX)"
mkdir -p "$t/tmux" "$t/home" "$t/state/busy" "$t/state/say" "$t/state/queue"
cleanup() { TMUX_TMPDIR="$t/tmux" tmux kill-server 2>/dev/null || true; rm -rf "$t"; }
trap cleanup EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
receipt() { python3 -I "$repo_dir/lib/team-receipt.py" "$@"; }

unset TMUX TMUX_PANE PROJECT_DIR SAY_MESSAGE_ID
export TMUX_TMPDIR="$t/tmux" HOME="$t/home"
export SAY_BUSY_DIR="$t/state/busy" SAY_REPORT_DIR="$t/state/say" SAY_QUEUE_DIR="$t/state/queue"
busy="$SAY_BUSY_DIR"

# ── ① confirm: 같은 본문만 수신으로 옮기고, 그 밖에는 조용히 exit 0 ──
printf 'hello   team\nworld' | receipt submit "$busy" k1 1111111111111111 team-lead backend-developer 42 || fail 'submit 실패'
out="$(printf '{"prompt":"other text"}' | receipt confirm "$busy" k1)"; rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && [ -f "$busy/k1.pending" ] && [ ! -e "$busy/k1.received" ] || fail '① 다른 prompt에 수신 처리됨'
out="$(printf '{"prompt":' | receipt confirm "$busy" k1 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && [ -f "$busy/k1.pending" ] || fail "① 깨진 JSON 처리: rc=$rc out=$out"
out="$(printf '{"prompt":"x"}' | receipt confirm "$busy" none 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] || fail '① 기록 없음에서 출력 또는 실패'
out="$(printf '{"prompt":"hello team world"}' | receipt confirm "$busy" k1)"
[ -z "$out" ] && [ ! -e "$busy/k1.pending" ] && grep -q '^1111111111111111 ' "$busy/k1.received" || fail '① 같은 본문(공백 정규화)이 수신 처리되지 않음'

# ── 세션: team-lead(수신 확인 미지원 파인)·backend-developer(지원 파인) ──
p="$t/proj"; mkdir -p "$p/team"
printf 'SESSION=rc-test\nteam-lead|claude-sonnet-5-5|high\nbackend-developer|claude-opus-5-5|medium\n' > "$p/team/members.conf"
tmux -f /dev/null new-session -d -s rc-test -x 200 -y 50 'sleep 600'
tmux split-window -t rc-test:0 "cat >> '$t/backend-developer.in'"
tmux set-option -t rc-test @project "$(realpath "$p")"
for v in SAY_BUSY_DIR SAY_REPORT_DIR SAY_QUEUE_DIR; do tmux set-environment -t rc-test "$v" "${!v}"; done
tmux set-option -p -t rc-test:0.0 @role team-lead
tmux set-option -p -t rc-test:0.1 @role backend-developer
tmux set-option -p -t rc-test:0.1 @team_receipt 1
for i in 0 1; do tmux set-option -p -t "rc-test:0.$i" @team_start_state ready; done
key="$(tmux display-message -p -t rc-test:0.1 '#{session_id}:#{pane_id}')"; key="${key//[^0-9A-Za-z]/_}"
gen() { tmux display-message -p -t rc-test:0.1 '#{pane_pid}'; }
run_team() { "$repo_dir/bin/team" "$@" "$p" < /dev/null 2>&1; }
status_line() { run_team status | grep "^$1 · "; }

# ── ② team status 수신 상태 ──
status_line team-lead | grep -q '수신 확인 미지원(재기동 후 표시)' || fail "② 미지원 표시 없음: $(status_line team-lead)"
status_line backend-developer | grep -q '수신' && fail "② 기록 없는데 수신 상태 표시: $(status_line backend-developer)"
printf 'm' | receipt submit "$busy" "$key" 2222222222222222 team-lead backend-developer "$(gen)"
status_line backend-developer | grep -q '최근 2222222222222222 제출 추정' || fail "② 제출 추정 아님: $(status_line backend-developer)"
read -r a b c d e f g < "$busy/$key.pending"; printf '%s %s %s %s %s %s %s\n' "$a" "$b" "$c" "$d" "$e" "$((f - 50))" "$g" > "$busy/$key.pending"
status_line backend-developer | grep -q '최근 2222222222222222 수신 미확인 — 파인 화면 확인' || fail "② 45초 경과 표시 아님: $(status_line backend-developer)"
printf '{"prompt":"m"}' | receipt confirm "$busy" "$key"
status_line backend-developer | grep -q '최근 2222222222222222 수신 확인' || fail "② 수신 확인 아님: $(status_line backend-developer)"
printf 'n' | receipt submit "$busy" "$key" 3333333333333333 team-lead backend-developer "$(gen)"
tmux respawn-pane -k -t rc-test:0.1 "cat >> '$t/backend-developer.in'"
status_line backend-developer | grep -q '최근 3333333333333333 수신 미확인(파인 교체)' || fail "② 파인 교체 표시 아님: $(status_line backend-developer)"
rm -f "$busy/$key".*

# ── ③~⑥ team retry 재제출 ──
record() { python3 -I "$repo_dir/lib/team-failures.py" record "$SAY_QUEUE_DIR/failures.jsonl" "$(realpath "$p")" rc-test backend-developer "$1" 00000000000000ff role_changed 0; }
sent() { grep -c -- "$1" "$t/backend-developer.in" 2>/dev/null || true; }
clear_busy() { rm -f "$busy/$key"; }   # 다음 retry가 큐가 아닌 즉시 전송을 타도록 직전 전송의 busy 표시를 지운다.

f1="$(record 'retry once body')"
out="$(run_team retry "$f1")" || fail "③ 첫 retry 실패: $out"
new1="$(grep -o '새 요청 [0-9a-f]\{16\}' <<< "$out" | cut -d' ' -f3)"
[ -n "$new1" ] || fail "③ 새 ID 출력 없음: $out"
read -r pending_id _ < "$busy/$key.pending"
[ "$pending_id" = "$new1" ] || fail "③ say가 새 ID로 제출하지 않음: $pending_id ≠ $new1"
clear_busy
out="$(run_team retry "$f1")" && fail "③ 두 번째 retry가 거절되지 않음: $out"
grep -q "이미 재제출됨: $f1 → $new1" <<< "$out" || fail "③ 거절 안내에 첫 새 ID 없음: $out"
sleep 0.5; [ "$(sent 'retry once body')" = 1 ] || fail "③ say 호출이 1회가 아님: $(sent 'retry once body')"

# ④ say가 실패하면 표식을 풀어 다시 retry할 수 있다(상태 경로를 만들 수 없게 해 say를 실패시킨다).
f2="$(record 'retry after failure body')"
: > "$t/blocker"
tmux set-environment -t rc-test SAY_BUSY_DIR "$t/blocker/busy"
out="$(run_team retry "$f2")" && fail "④ say 실패인데 retry가 성공함: $out"
[ ! -e "$SAY_QUEUE_DIR/retried/$f2" ] || fail '④ say 실패 뒤 재제출 표식이 남음'
tmux set-environment -t rc-test SAY_BUSY_DIR "$SAY_BUSY_DIR"
out="$(run_team retry "$f2")" || fail "④ 표식 해제 뒤 retry 실패: $out"
clear_busy

# ⑤ failures에는 reason과 재제출 표시, status 실패 수에서는 재제출 항목 제외
f3="$(record 'not retried body')"
list="$(run_team failures)"
grep -q "^$f1 · backend-developer · .* · role_changed · 재제출됨 → $new1 · " <<< "$list" || fail "⑤ failures 재제출 표시 없음: $list"
grep -q "^$f3 · backend-developer · .* · role_changed · \"not retried body\"" <<< "$list" || fail "⑤ failures reason 표시 없음: $list"
run_team status | grep -q '^  전송 실패 1건' || fail "⑤ status 실패 수가 재제출 항목을 셈: $(run_team status)"

# ⑥ 같은 실패 ID로 동시에 retry 둘 → say 호출 1회
run_team retry "$f3" > "$t/r1" & r1=$!
run_team retry "$f3" > "$t/r2" & r2=$!
wait "$r1"; rc1=$?; wait "$r2"; rc2=$?
[ $((rc1 + rc2)) -ge 1 ] && { [ "$rc1" = 0 ] || [ "$rc2" = 0 ]; } || fail "⑥ 정확히 하나만 성공해야 함: rc1=$rc1 rc2=$rc2 $(cat "$t/r1" "$t/r2")"
sleep 0.5; [ "$(sent 'not retried body')" = 1 ] || fail "⑥ 동시 retry에서 say 호출이 1회가 아님: $(sent 'not retried body')"

# ── ⑦ 원장: 수신과 종료를 요청 ID로 남기고, 참고 알림만 받은 턴은 finish가 0을 돌려준다 ──
ev() { python3 -I -c 'import json,sys; print(" ".join(e["event"]+":"+e.get("kind","") for e in map(json.loads, open(sys.argv[1])) if e["id"]==sys.argv[2]))' "$busy/events.jsonl" "$1"; }
printf 'Task: 9. Result: note. fyi' | receipt submit "$busy" k7 7777777777777777 team-lead backend-developer 42 note
printf '{"prompt":"Task: 9. Result: note. fyi"}' | receipt confirm "$busy" k7
receipt finish "$busy" k7 || fail '⑦ note 턴이 미보고 신호 생략으로 판정되지 않음'
[ "$(ev 7777777777777777)" = 'received:note finished:note' ] || fail "⑦ 원장: $(ev 7777777777777777)"
receipt finish "$busy" k7 && fail '⑦ 같은 턴 종료가 두 번 기록됨'
# 다음 턴이 say 요청이 아니면 이전 요청의 종료로 기록하지 않고, 일반 요청은 미보고 판정 대상이다.
printf 'Task: 9. Request: do' | receipt submit "$busy" k7 8888888888888888 team-lead backend-developer 42 -
printf '{"prompt":"Task: 9. Request: do"}' | receipt confirm "$busy" k7
printf '{"prompt":"typed by user"}' | receipt confirm "$busy" k7
receipt finish "$busy" k7 && fail '⑦ 사용자 입력 턴이 이전 요청 종료로 기록됨'
printf 'x' | receipt submit "$busy" k7 9999999999999999 team-lead backend-developer 42 -
printf '{"prompt":"x"}' | receipt confirm "$busy" k7
receipt finish "$busy" k7 && fail '⑦ 일반 요청 턴이 note로 판정됨'
[ "$(ev 9999999999999999)" = 'received:- finished:-' ] || fail "⑦ 일반 요청 원장: $(ev 9999999999999999)"
# 이전 6칸 .pending도 수신 처리된다.
printf '6666666666666666 a b 42 %s %s\n' "$(python3 -I -c 'import hashlib;print(hashlib.sha256(b"old").hexdigest())')" "$(date +%s)" > "$busy/k6.pending"
printf '{"prompt":"old"}' | receipt confirm "$busy" k6; [ -f "$busy/k6.received" ] || fail '⑦ 이전 형식 .pending 미수신'

# ⑦-2 늦은 수신 확인: 두 제출이 겹쳐도 먼저 보낸 요청의 확인을 놓치지 않는다. 다른 파인 세대의 Stop은 새 턴을 종료로 기록하지 않는다.
printf 'first body' | receipt submit "$busy" k8 a000000000000001 team-lead backend-developer 42 -
printf 'second body' | receipt submit "$busy" k8 a000000000000002 team-lead backend-developer 42 -
printf '{"prompt":"first body"}' | receipt confirm "$busy" k8
receipt received "$busy" a000000000000001 || fail '⑦-2 겹친 제출의 먼저 보낸 요청이 수신되지 않음'
receipt finish "$busy" k8 41 && fail '⑦-2 다른 세대 Stop이 종료를 기록함'
receipt finish "$busy" k8 42; [ "$(ev a000000000000001)" = 'received:- finished:-' ] || fail "⑦-2 원장: $(ev a000000000000001)"
printf '{"prompt":"second body"}' | receipt confirm "$busy" k8
receipt received "$busy" a000000000000002 || fail '⑦-2 두 번째 요청 수신 안 됨'
receipt unsubmit "$busy" k8 zzz; [ ! -s "$busy/k8.pending" ] || fail '⑦-2 확인된 제출이 .pending에 남음'
# 재제출 계보는 따로 흘린 제출에도 이어진다(요청별 표식).
receipt event "$busy" b000000000000002 queued retry_of=b000000000000001
receipt event "$busy" b000000000000002 submitted
grep -q '"id": "b000000000000002", "event": "submitted".*"retry_of": "b000000000000001"' "$busy/events.jsonl" || fail '⑦-2 따로 흘린 제출에 retry_of 없음'

# ── ⑧ 이미 수신된 원래 요청의 실패는 재제출하지 않는다. 재제출은 원래 요청 ID를 retry_of로 잇는다 ──
python3 -I "$repo_dir/lib/team-receipt.py" event "$busy" 00000000000000ee received
f8="$(python3 -I "$repo_dir/lib/team-failures.py" record "$SAY_QUEUE_DIR/failures.jsonl" "$(realpath "$p")" rc-test backend-developer 'already received body' 00000000000000ee retries_exhausted 3)"
out="$(run_team retry "$f8")" && fail "⑧ 수신된 요청이 재제출됨: $out"
grep -q '이미 수신됐습니다' <<< "$out" || fail "⑧ 거절 안내 없음: $out"
[ ! -e "$SAY_QUEUE_DIR/retried/$f8" ] || fail '⑧ 거절했는데 재제출 표식이 남음'
grep -q '"retry_of": "00000000000000ff"' "$busy/events.jsonl" || fail '⑧ 재제출 이벤트에 retry_of 없음'

echo 'PASS: team_receipt_test'
