#!/bin/bash
# 기준선 계측: 허용 필드만 기록하고 원문이 새 파일·진단에 남지 않는지 합성 입력으로 검증한다.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT_DIR="$repo_dir"   # role_prompt_content가 lib/team-core.md를 읽음
tool="$repo_dir/lib/team-baseline.py"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
fail() { printf '실패: %s\n' "$*" >&2; exit 1; }

# 합성 원문 표식. 새 기록·진단 어디에도 나타나면 안 된다.
SECRET=ZZSECRETMARK
MID=0123456789abcdef0123456789abcdef
TID=fedcba9876543210fedcba9876543210
SID=11111111-2222-3333-4444-555555555555
TURN=turn-aaaa-bbbb-cccc
PANE='$3:%12'

new_run() {
    # 사용법: new_run <디렉터리> [kind] — 소유자 전용 실행 디렉터리와 명세를 만든다.
    local run="$1" kind="${2:-synthetic}"
    mkdir -p "$run"; chmod 700 "$run"
    cat > "$run/run.json" <<EOF
{"kind": "$kind", "revision": "abc1234", "project": "$run/project", "tmux_socket": "$run/tmux/tmux-$(id -u)/default",
 "session_name": "bl", "roles": [
  {"role": "lead", "provider": "claude", "cli_version": "2.1.0", "model": "claude-x", "effort": "high", "auth_mode": "subscription"},
  {"role": "architect", "provider": "codex", "cli_version": "0.1.0", "model": "gpt-x", "effort": "medium", "auth_mode": "chatgpt"}]}
EOF
    chmod 600 "$run/run.json"
}

field() {
    # 사용법: field <events.jsonl> <줄 번호> <필드> — 레코드 필드를 JSON으로 출력한다.
    python3 -I -c 'import json,sys; print(json.dumps(json.loads(open(sys.argv[1]).read().splitlines()[int(sys.argv[2])-1])[sys.argv[3]]))' "$@"
}

lines() { if [ -f "$1" ]; then grep -c '' "$1"; else echo 0; fi; }

no_secret() {
    # 실행 디렉터리와 캡처한 진단에서 원문 표식을 찾는다.
    ! grep -rqF "$SECRET" "$@" || fail "원문이 남음: $(grep -rlF "$SECRET" "$@")"
}

run="$test_dir/run"
new_run "$run"
ev="$run/events.jsonl"
out="$test_dir/out"; err="$test_dir/err"

# ── 1. record: 정상 기록과 스키마 ─────────────────────────────
python3 "$tool" record "$run" send_requested message_id=$MID task_id=$TID from_role=lead to_role=architect \
    pane_id="$PANE" receiver_state=busy >"$out" 2>"$err" || fail 'record 정상 입력 실패'
[ "$(lines "$ev")" = 1 ] || fail 'record가 한 줄을 쓰지 않음'
[ "$(field "$ev" 1 version)" = 1 ] || fail 'version'
[ "$(field "$ev" 1 event)" = '"send_requested"' ] || fail 'event'
[ "$(field "$ev" 1 message_id)" = "\"$MID\"" ] || fail 'message_id'
[ "$(field "$ev" 1 attempt_id)" = null ] || fail '없는 필드는 null'
[ "$(field "$ev" 1 receiver_state)" = '"busy"' ] || fail 'receiver_state'
field "$ev" 1 mono_ns | grep -qE '^[0-9]+$' || fail 'mono_ns 정수'
field "$ev" 1 event_id | grep -qE '^"[0-9a-f]{32}"$' || fail 'event_id'
[ "$(stat -c %a "$ev")" = 600 ] || fail '이벤트 파일 권한 600'
[ ! -s "$out" ] && [ ! -s "$err" ] || fail 'record 성공 시 출력 없음'

python3 "$tool" record "$run" usage role=architect provider=codex model=gpt-x usage_scope=attempt \
    usage_id=$TURN input_tokens=10 cache_read_tokens=0 output_tokens=5 || fail 'usage 기록 실패'
[ "$(field "$ev" 2 cache_write_tokens)" = null ] || fail '모르는 토큰은 null'
[ "$(field "$ev" 2 input_tokens)" = 10 ] || fail '토큰 정수'

# ── 2. record: 잘못된 입력은 고정 오류 코드, 원문 없는 진단 ───────
reject() {
    # 사용법: reject <설명> <record 인자...> — 실패와 무기록·무원문을 확인한다.
    local what="$1" before; shift
    before="$(lines "$ev")"
    if python3 "$tool" record "$run" "$@" >"$out" 2>"$err"; then fail "거부되지 않음: $what"; fi
    [ "$(lines "$ev")" = "$before" ] || fail "거부했는데 기록됨: $what"
    [ ! -s "$out" ] || fail "stdout 출력: $what"
    grep -qE '^team-baseline: E[A-Z_]+$' "$err" || fail "고정 오류 코드 아님: $what"
    no_secret "$run" "$out" "$err"
}
reject '잘못된 ID' send_requested message_id=$SECRET
reject '대문자 ID' send_requested message_id=${MID^^}
reject '여분 필드' send_requested prompt=$SECRET
reject '등호 없는 인자' send_requested $SECRET
reject '중복 필드' send_requested message_id=$MID message_id=$MID
reject '모르는 사건' "$SECRET"
reject '명세에 없는 역할' send_requested to_role=$SECRET
reject '잘못된 공급자' usage provider=$SECRET
reject '음수 토큰' usage input_tokens=-1
reject '사건에 없는 결과' submit_ok outcome=approved
reject '잘못된 결과' task_finished outcome=$SECRET
python3 "$tool" record "$run" task_finished task_id=$MID outcome=approval_unverified || fail '승인 미확인 결과 기록 실패'
[ "$(tail -1 "$ev" | python3 -c 'import json,sys;print(json.load(sys.stdin)["outcome"])')" = approval_unverified ] || fail '승인 미확인 결과값'
reject '잘못된 파인' send_requested pane_id=$SECRET
reject '잘못된 모델' usage model="a b $SECRET"

# ── 3. 실행 디렉터리·파일 보호 ───────────────────────────────
reject_run() {
    # 사용법: reject_run <설명> <실행 디렉터리>
    if python3 "$tool" record "$2" pane_ready role=lead outcome=ok >"$out" 2>"$err"; then fail "거부되지 않음: $1"; fi
    grep -qE '^team-baseline: E[A-Z_]+$' "$err" || fail "고정 오류 코드 아님: $1"
}
loose="$test_dir/loose"; new_run "$loose"; chmod 755 "$loose"
reject_run '0700 아닌 실행 디렉터리' "$loose"
ln -s "$run" "$test_dir/link"
reject_run '심볼릭 링크 실행 디렉터리' "$test_dir/link"
noman="$test_dir/noman"; mkdir -m 700 "$noman"
reject_run '명세 없는 실행 디렉터리' "$noman"
openspec="$test_dir/openspec"; new_run "$openspec"; chmod 644 "$openspec/run.json"
reject_run '공유 가능한 명세' "$openspec"
badkind="$test_dir/badkind"; new_run "$badkind" other
reject_run '잘못된 실험 유형' "$badkind"
symev="$test_dir/symev"; new_run "$symev"; ln -s "$test_dir/elsewhere" "$symev/events.jsonl"
reject_run '심볼릭 링크 이벤트 파일' "$symev"
[ ! -e "$test_dir/elsewhere" ] || fail '링크 대상에 기록됨'

# ── 4. 동시 append: 레코드가 섞이지 않는다 ───────────────────
conc="$test_dir/conc"; new_run "$conc"
pids=()
for i in $(seq 1 40); do
    python3 "$tool" record "$conc" attempt_started message_id=$MID to_role=architect & pids+=($!)
done
for p in "${pids[@]}"; do wait "$p" || fail '동시 기록 실패'; done
python3 -I - "$conc/events.jsonl" <<'PY' || fail '동시 append 레코드 손상'
import json, sys
recs = [json.loads(line) for line in open(sys.argv[1])]
assert len(recs) == 40 and len({r["event_id"] for r in recs}) == 40
PY

# ── 5. hook: 양쪽 공급자 훅을 같은 사건 형태로 투영 ────────────
hook() {
    # 사용법: hook <역할> <공급자> <JSON> — stdout·stderr를 캡처하고 성공을 확인한다.
    printf '%s' "$3" | python3 "$tool" hook "$run" "$1" "$2" "$PANE" >"$out" 2>"$err" || fail "hook 비정상 종료: $3"
    [ ! -s "$out" ] && [ ! -s "$err" ] || fail "hook 출력: $3"
}
: > "$ev"
hook lead claude "{\"hook_event_name\":\"UserPromptSubmit\",\"session_id\":\"$SID\",\"transcript_path\":\"/x/$SECRET.jsonl\",\"cwd\":\"/$SECRET\",\"prompt\":\"[baseline:$MID:$TID] $SECRET prompt\"}"
hook lead claude "{\"hook_event_name\":\"PreToolUse\",\"session_id\":\"$SID\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo $SECRET\"}}"
hook lead claude "{\"hook_event_name\":\"Stop\",\"session_id\":\"$SID\",\"last_assistant_message\":\"$SECRET answer\"}"
hook lead claude "{\"hook_event_name\":\"StopFailure\",\"session_id\":\"$SID\",\"error\":\"$SECRET error\"}"
hook architect codex "{\"hook_event_name\":\"SessionStart\",\"session_id\":\"$SID\",\"source\":\"startup\",\"model\":\"gpt-x\"}"
hook architect codex "{\"hook_event_name\":\"UserPromptSubmit\",\"session_id\":\"$SID\",\"turn_id\":\"$TURN\",\"prompt\":\"$SECRET unmarked\"}"
hook architect codex "{\"hook_event_name\":\"Stop\",\"session_id\":\"$SID\",\"turn_id\":\"$TURN\",\"last_assistant_message\":\"$SECRET\"}"
# 형식이 틀린 공급자 ID는 null, 표식이 본문 중간에 있으면 ID로 읽지 않는다.
hook architect codex "{\"hook_event_name\":\"UserPromptSubmit\",\"session_id\":\"$SECRET id\",\"turn_id\":\"$SECRET/../x\",\"prompt\":\"x [baseline:$MID:$TID]\"}"
python3 -I - "$ev" "$MID" "$TID" "$SID" "$TURN" <<'PY' || fail '훅 투영 결과가 다름'
import json, sys
path, mid, tid, sid, turn = sys.argv[1:]
recs = [json.loads(line) for line in open(path)]
got = [(r["event"], r["role"], r["provider"], r["pane_id"], r["message_id"], r["task_id"], r["session_id"], r["turn_id"]) for r in recs]
want = [
    ("turn_started", "lead", "claude", "$3:%12", mid, tid, sid, None),
    ("turn_stopped", "lead", "claude", "$3:%12", None, None, sid, None),
    ("turn_interrupted", "lead", "claude", "$3:%12", None, None, sid, None),
    ("hook_seen", "architect", "codex", "$3:%12", None, None, sid, None),
    ("turn_started", "architect", "codex", "$3:%12", None, None, sid, turn),
    ("turn_stopped", "architect", "codex", "$3:%12", None, None, sid, turn),
    ("turn_started", "architect", "codex", "$3:%12", None, None, None, None),
]
assert got == want, got
PY

# 파싱 오류·잘못된 인자·쓰기 실패는 본문 없이 미관측으로 끝나고 기존 흐름을 막지 않는다.
before="$(lines "$ev")"
hook lead claude "{\"hook_event_name\":\"UserPromptSubmit\",\"prompt\":\"$SECRET"
hook lead claude "[\"$SECRET\"]"
printf '{"hook_event_name":"Stop"}' | python3 "$tool" hook "$run" "$SECRET" claude "$PANE" >"$out" 2>"$err" || fail '잘못된 역할 훅이 실패함'
[ ! -s "$out" ] && [ ! -s "$err" ] || fail '잘못된 역할 훅 출력'
printf '{"hook_event_name":"Stop"}' | python3 "$tool" hook "$run" lead codex "$PANE" >"$out" 2>"$err" || fail '공급자 불일치 훅이 실패함'
[ "$(lines "$ev")" = "$before" ] || fail '잘못된 훅 입력이 기록됨'
wf="$test_dir/wf"; new_run "$wf"; mkdir "$wf/events.jsonl"
printf '%s' "{\"hook_event_name\":\"Stop\",\"last_assistant_message\":\"$SECRET\"}" \
    | python3 "$tool" hook "$wf" lead claude "$PANE" >"$out" 2>"$err" || fail '쓰기 실패 훅이 실패함'
[ ! -s "$out" ] && [ ! -s "$err" ] || fail '쓰기 실패 훅 출력'
if python3 "$tool" record "$wf" pane_ready role=lead outcome=ok >"$out" 2>"$err"; then fail '쓰기 실패 record가 성공함'; fi
grep -qx 'team-baseline: EWRITE' "$err" || fail '쓰기 실패 오류 코드'

# Codex 모델 요청 훅은 시도별 사용량으로, 중단 훅은 turn_interrupted로 투영한다. 오류 원문·비정상 숫자는 버린다.
: > "$ev"
hook architect codex "{\"hook_event_name\":\"PostModelRequest\",\"session_id\":\"$SID\",\"turn_id\":\"$TURN\",\"model\":\"gpt-x\",\"status\":\"completed\",\"error\":null,\"token_usage\":{\"input_tokens\":120,\"cached_input_tokens\":80,\"cache_write_input_tokens\":12,\"output_tokens\":7,\"reasoning_output_tokens\":3,\"total_tokens\":127}}"
hook architect codex "{\"hook_event_name\":\"PostModelRequest\",\"session_id\":\"$SID\",\"turn_id\":\"$TURN\",\"model\":\"$SECRET x\",\"status\":\"failed\",\"error\":\"$SECRET\",\"token_usage\":{\"input_tokens\":-1,\"cached_input_tokens\":true,\"output_tokens\":\"9\"}}"
hook architect codex "{\"hook_event_name\":\"PostModelRequest\",\"session_id\":\"$SID\",\"turn_id\":\"$TURN\",\"status\":\"cancelled\",\"token_usage\":null}"
hook architect codex "{\"hook_event_name\":\"Interrupt\",\"session_id\":\"$SID\",\"turn_id\":\"$TURN\"}"
python3 -I - "$ev" "$SID" "$TURN" <<'PY' || fail 'Codex 사용량·중단 투영 결과가 다름'
import json, sys
path, sid, turn = sys.argv[1:]
recs = [json.loads(line) for line in open(path)]
got = [(r["event"], r["session_id"], r["turn_id"], r["model"], r["usage_scope"], r["input_tokens"], r["cache_read_tokens"], r["cache_write_tokens"], r["output_tokens"]) for r in recs]
want = [
    ("usage", sid, turn, "gpt-x", "attempt", 120, 80, 12, 7),
    ("usage", sid, turn, None, "attempt", None, None, None, None),
    ("usage", sid, turn, None, "attempt", None, None, None, None),
    ("turn_interrupted", sid, turn, None, None, None, None, None, None),
]
assert got == want, got
PY

echo "team_baseline_test: task1 ok"

# ── 6. setup-team.sh: 실험 격리 확인 ─────────────────────────
# 테스트의 tmux는 전용 -S 소켓 또는 전용 TMUX_TMPDIR만 쓴다. 운영 세션은 같은 이름의 모의 세션으로 대신한다.
members_sum="$(sha256sum < "$repo_dir/team/members.conf")"
iso="$test_dir/iso"; new_run "$iso"
mkdir -p "$iso/project/team" "$iso/tmux" "$test_dir/home"; chmod 700 "$iso/tmux"
printf 'SESSION=bl\nlead|claude-x|high\narchitect|gpt-x|medium\n' > "$iso/project/team/members.conf"
iso_sock="$iso/tmux/tmux-$(id -u)/default"
op_sock="$test_dir/op.sock"
cleanup_tmux() { command tmux -S "$op_sock" kill-server 2>/dev/null || true; command tmux -S "$iso_sock" kill-server 2>/dev/null || true; }
trap 'cleanup_tmux; rm -rf "$test_dir"' EXIT
command tmux -S "$op_sock" new-session -d -s bl
op_before="$(command tmux -S "$op_sock" list-panes -a -F '#{session_name} #{pane_id} #{pane_pid}')"

setup_run() {
    # 사용법: setup_run <프로젝트> [VAR=값...] — 최소 PATH·임시 HOME으로 실행해 CLI 확인 단계에서 멈추게 한다.
    local project="$1"; shift
    env -u TMUX -u CODEX_HOME -u CLAUDE_CONFIG_DIR HOME="$iso/home" PATH=/usr/bin:/bin TMUX_TMPDIR="$iso/tmux" TEAM_BASELINE_DIR="$iso" \
        SAY_BUSY_DIR="$iso/busy" SAY_REPORT_DIR="$iso/say" SAY_QUEUE_DIR="$iso/queue" "$@" \
        bash "$repo_dir/setup-team.sh" "$project" >"$out" 2>&1
}
refused() {
    # 사용법: refused <설명> <프로젝트> [VAR=값...] — 격리 불일치로 거부되고 사건·파일을 남기지 않는지 본다.
    local what="$1"; shift
    if setup_run "$@"; then fail "setup이 거부하지 않음: $what"; fi
    grep -qE '기준선 실행 명세|이미 있습니다' "$out" || fail "격리 거부 사유 없음: $what"
    [ ! -e "$iso/events.jsonl" ] && [ ! -e "$iso/project/.team" ] || fail "거부 전에 기록·생성됨: $what"
}
refused '운영 소켓 상속' "$iso/project" TMUX="$op_sock,1,0"
# 공급자 홈은 실행 디렉터리 안이어야 한다. 상속된 CODEX_HOME·CLAUDE_CONFIG_DIR이나 바깥 HOME은 원래 인증과 연결되므로 거부한다.
refused 'Codex 홈 상속' "$iso/project" CODEX_HOME="$test_dir/home/.codex"
refused 'Claude 설정 상속' "$iso/project" CLAUDE_CONFIG_DIR="$test_dir/home/.claude"
refused '실행 밖 HOME' "$iso/project" HOME="$test_dir/home"
# 같은 실행 디렉터리의 동시 기동은 잠금으로 막는다. 잠금이 있으면 세션을 건드리지 않고 거부한다.
mkdir "$iso/setup.lock"
refused '같은 실행 동시 기동' "$iso/project"
rmdir "$iso/setup.lock"
refused '실행 밖 상태 경로' "$iso/project" SAY_QUEUE_DIR="$test_dir/queue"
other="$test_dir/other"; mkdir -p "$other/team"; cp "$iso/project/team/members.conf" "$other/team/"
refused '명세와 다른 프로젝트' "$other"
sed -i 's/"architect", "provider": "codex"/"architect", "provider": "claude"/' "$iso/run.json"
refused '역할·공급자 불일치' "$iso/project"
sed -i 's/"architect", "provider": "claude"/"architect", "provider": "codex"/' "$iso/run.json"
# 이미 있는 실험 세션은 종료·재사용하지 않고 거부한다.
env -u TMUX TMUX_TMPDIR="$iso/tmux" tmux new-session -d -s bl
iso_before="$(command tmux -S "$iso_sock" list-panes -a -F '#{pane_id} #{pane_pid}')"
refused '기존 실험 세션' "$iso/project"
[ "$(command tmux -S "$iso_sock" list-panes -a -F '#{pane_id} #{pane_pid}')" = "$iso_before" ] || fail '기존 실험 세션이 바뀜'
command tmux -S "$iso_sock" kill-server
# 명세와 맞으면 setup_started를 기록한다. 최소 PATH라 CLI 확인 단계에서 세션 생성 전에 멈춘다.
if ! PATH=/usr/local/bin:/usr/bin:/bin command -v claude >/dev/null; then
    if setup_run "$iso/project"; then fail '최소 PATH에서 setup이 계속됨'; fi
    grep -q '누락된 의존성' "$out" || fail 'CLI 확인 단계 전에 멈춤'
    [ "$(field "$iso/events.jsonl" 1 event)" = '"setup_started"' ] || fail 'setup_started 누락'
    ! command tmux -S "$iso_sock" has-session 2>/dev/null || fail '실험 세션이 생성됨'
    [ ! -e "$iso/setup.lock" ] || fail '종료 후 기동 잠금이 남음'
    rm "$iso/events.jsonl"
fi
# 실험 모드는 확인 뒤에 세션이 생겨도 종료하지 않는다. 일반 실행만 기존 세션을 종료한다.
(
    source "$repo_dir/tests/lib.sh"
    load_functions replace_existing_session
    RED='' NC='' SESSION=bl calls="$test_dir/tmux-calls"
    # 가짜 tmux: 첫 has-session은 없음, 이후는 있음(확인 사이에 외부 세션이 생기는 경합).
    tmux() { echo "$1" >> "$calls"; [ "$1" != has-session ] && return 0; [ "$(grep -c has-session "$calls")" -gt 1 ]; }
    : > "$calls"; TEAM_BASELINE_DIR="$iso" replace_existing_session >/dev/null 2>&1 || true
    ! grep -q kill-session "$calls" || fail '실험 모드에서 세션을 종료함'
    : > "$calls"; echo has-session > "$calls"; TEAM_BASELINE_DIR="$iso" replace_existing_session >/dev/null 2>&1 && fail '실험 모드에서 기존 세션을 거부하지 않음'
    ! grep -q kill-session "$calls" || fail '실험 모드에서 기존 세션을 종료함'
    : > "$calls"; echo has-session > "$calls"; TEAM_BASELINE_DIR='' replace_existing_session >/dev/null 2>&1 || fail '일반 실행 세션 정리 실패'
    grep -q kill-session "$calls" || fail '일반 실행이 기존 세션을 종료하지 않음'
)
# 상속된 BASELINE_LOCK은 일반 기동이 쓰지 않는다.
inherited="$test_dir/inherited.lock"; mkdir "$inherited"
env -u TMUX TMUX_TMPDIR="$iso/tmux" HOME="$test_dir/home" PATH=/usr/bin:/bin BASELINE_LOCK="$inherited" bash "$repo_dir/setup-team.sh" "$iso/project" >/dev/null 2>&1 || true
[ -d "$inherited" ] || fail '상속된 BASELINE_LOCK을 지움'
# 상대 경로는 파인 cwd가 바뀌면 다른 곳을 가리키므로 export 전에 절대 경로로 바꾼다.
(
    source "$repo_dir/tests/lib.sh"
    load_functions baseline_abs_paths
    cd "$test_dir"
    TEAM_BASELINE_DIR=iso BUSY_STATE_DIR=iso/busy REPORT_STATE_DIR=./iso/say QUEUE_STATE_DIR=iso/../iso/queue
    baseline_abs_paths
    [ "$TEAM_BASELINE_DIR $BUSY_STATE_DIR $REPORT_STATE_DIR $QUEUE_STATE_DIR" = "$iso $iso/busy $iso/say $iso/queue" ] \
        || fail "상대 경로 정규화: $TEAM_BASELINE_DIR $BUSY_STATE_DIR $REPORT_STATE_DIR $QUEUE_STATE_DIR"
)
[ "$(command tmux -S "$op_sock" list-panes -a -F '#{session_name} #{pane_id} #{pane_pid}')" = "$op_before" ] || fail '운영 모의 세션이 바뀜'
python3 "$tool" verify "$iso" "$iso/project" "$iso_sock" bl "$iso/busy" "$iso/say" "$iso/queue" lead:claude architect:codex \
    || fail '일치하는 명세의 verify 실패'

# ── 7. 생성 훅: 원문 로깅을 recorder로 바꾸고 busy·report·drain·rtk 유지 ──
(
    source "$repo_dir/tests/lib.sh"
    load_functions start_claude_in_pane role_path write_codex_role_agents resolve_role_file stop_hook_cmd_for_role shell_quote \
        say_state_exports baseline_hook_cmd pane_state_key role_prompt_content handoff_rows role_in \
        team_owned_record team_owned_adopt_identical
    tmux() { case "$1" in display-message) printf '%s\n' '$5:%9' ;; esac; }
    wait_claude_ready() { return 0; }
    YELLOW='' RED='' GREEN='' NC=''
    fakebin="$test_dir/fakebin"; mkdir -p "$fakebin"; printf '#!/bin/sh\n' > "$fakebin/claude"; chmod +x "$fakebin/claude"
    PATH="$fakebin:$PATH"
    PROJECT_DIR="$iso/project" TEAM_SKILLS_ROOT="$iso/project/.team" RUNTIME_DIR="$iso/project/.team/_runtime"
    TEAM_DIR="$repo_dir/team" BIN_DIR="$repo_dir/bin" SESSION=bl BASELINE_TOOL="$tool"
    BUSY_STATE_DIR="$iso/busy" REPORT_STATE_DIR="$iso/say" QUEUE_STATE_DIR="$iso/queue"
    MEMBER_NAMES=(lead architect)
    declare -A CLAUDE_PLUGIN_ROLES=() CLAUDE_PLUGIN_MARKETPLACES=()
    printf '# role\n' > "$iso/project/team/lead.md"; printf '# role\n' > "$iso/project/team/architect.md"

    # 기본 실행: 기존 훅과 환경을 그대로 둔다.
    unset TEAM_BASELINE_DIR
    [[ "$(say_state_exports)" != *TEAM_BASELINE_DIR* ]] || fail '기본 실행에 계측 환경이 들어감'
    start_claude_in_pane bl:0.0 claude-x lead high || fail '기본 Claude 기동 실패'
    grep -q 'log-hook' "$RUNTIME_DIR/lead.settings.json" && ! grep -q 'team-baseline' "$RUNTIME_DIR/lead.settings.json" \
        || fail '기본 Claude 훅이 바뀜'

    export TEAM_BASELINE_DIR="$iso"
    [[ "$(say_state_exports)" == *"TEAM_BASELINE_DIR='$iso'"* ]] || fail '계측 실행 환경 전달 누락'
    start_claude_in_pane bl:0.0 claude-x lead high || fail '계측 Claude 기동 실패'
    work="$iso/project/.team/architect"; mkdir -p "$work"
    write_codex_role_agents architect "$work" 0.1 key || fail '계측 Codex 훅 생성 실패'
    python3 -I - "$RUNTIME_DIR/lead.settings.json" "$work/.codex/hooks.json" <<'PY' || fail '계측 훅 구성이 다름'
import json, sys
claude = json.load(open(sys.argv[1]))["hooks"]
codex = json.load(open(sys.argv[2]))["hooks"]
def cmds(entries):
    return [h["command"] for e in entries for h in e["hooks"]]
for hooks, provider in ((claude, "claude"), (codex, "codex")):
    assert "log-hook" not in json.dumps(hooks), provider
    start = cmds(hooks["UserPromptSubmit"])
    assert "team-baseline.py" in start[0] and f" {provider} " in start[0] and "'$5:%9'" in start[0], (provider, start)
    assert "/busy" in start[1], provider
    stop = cmds(hooks["Stop"])
    assert "team-baseline.py" in stop[0] and "--drain-one" in stop[1] and "TEAM_BASELINE_DIR=" in stop[1], provider
    assert any("team-baseline.py" in c for c in cmds(hooks["SessionStart"])), provider
assert cmds(claude["PreToolUse"]) == ["rtk hook claude"]
assert "PreToolUse" not in codex
assert all("team-baseline.py" in cmds(codex[k])[0] for k in ("PostModelRequest", "Interrupt"))
assert "PostModelRequest" not in claude and "Interrupt" not in claude
assert "team-baseline.py" in cmds(claude["StopFailure"])[0]
PY
    # 생성된 recorder 명령을 그대로 실행해 파인 ID가 기록되는지 본다.
    rec_cmd="$(python3 -I -c 'import json,sys; print([h["command"] for e in json.load(open(sys.argv[1]))["hooks"]["UserPromptSubmit"] for h in e["hooks"]][0])' "$work/.codex/hooks.json")"
    printf '{"hook_event_name":"UserPromptSubmit","prompt":"[baseline:%s:%s] %s"}' "$MID" "$TID" "$SECRET" \
        | bash -c "$rec_cmd" || fail 'recorder 명령 실행 실패'
    [ "$(field "$iso/events.jsonl" 1 pane_id)" = '"$5:%9"' ] && [ "$(field "$iso/events.jsonl" 1 role)" = '"architect"' ] \
        || fail 'recorder 명령 기록 불일치'
    rm "$iso/events.jsonl"
    # 사용자가 고친 hooks.json은 덮어쓰지 않고, 계측 실행이면 기동을 보류한다.
    rm -f "$work/.ai-setup-owned"; printf '{"hooks":{}}' > "$work/.codex/hooks.json"
    if write_codex_role_agents architect "$work" 0.1 key 2>/dev/null; then fail '사용자 훅이 있는데 계측 기동을 보류하지 않음'; fi
    [ "$(cat "$work/.codex/hooks.json")" = '{"hooks":{}}' ] || fail '사용자 hooks.json을 덮어씀'
)

# ── 8. say: 전달 사건 기록 ──────────────────────────────────
srun="$test_dir/srun"; new_run "$srun"
sev="$srun/events.jsonl"
mkdir -p "$test_dir/saybin"
# 합성 TUI. 보낸 메시지는 식별 접두사 길이까지만 남겨 원문 덤프를 만들지 않는다.
cat > "$test_dir/saybin/tmux" <<'EOF'
#!/bin/bash
case "$1" in
    display-message)
        case "${*: -1}" in
            '#{session_name}:#{window_index}.#{pane_index}') echo 'bl:0.1' ;;
            '#{session_id}:#{pane_id}') echo '$7:%11' ;;
            '#{pane_dead}') echo "${FAKE_PANE_DEAD:-0}" ;;
            '#{@role}') echo "${FAKE_ROLE:-architect}" ;;
        esac ;;
    capture-pane) printf '%s\n' "${FAKE_CAPTURE_SCREEN:-}" ;;
    send-keys) [ "$4" = -l ] && printf '%s\n' "${6:0:43}" >> "$FAKE_TMUX_LOG" ;;
    list-panes) echo '1 architect' ;;
esac
exit 0
EOF
chmod +x "$test_dir/saybin/tmux"
say_env() {
    env PATH="$test_dir/saybin:$PATH" TMUX_PANE= TEAM_BASELINE_DIR="$srun" SAY_BUSY_DIR="$srun/busy" SAY_REPORT_DIR="$srun/say" \
        SAY_QUEUE_DIR="$srun/queue" FAKE_TMUX_LOG="$test_dir/sent.log" "$@"
}
mid() { printf '%032x' "$1"; }
events() {
    # 사용법: events <message_id> — 해당 메시지의 사건(결과 포함)을 순서대로 출력한다.
    python3 -I -c '
import json, os, sys
recs = [json.loads(l) for l in open(sys.argv[1])] if os.path.exists(sys.argv[1]) else []
print(" ".join(r["event"] + (":" + r["outcome"] if r["outcome"] else "") for r in recs if r["message_id"] == sys.argv[2]))' "$sev" "$1"
}
first_field() {
    # 사용법: first_field <message_id> <필드> — 해당 메시지 첫 사건의 필드를 출력한다.
    python3 -I -c 'import json,sys; print([json.loads(l) for l in open(sys.argv[1]) if json.loads(l)["message_id"]==sys.argv[2]][0][sys.argv[3]])' "$sev" "$1" "$2"
}
wait_events() {
    # 사용법: wait_events <message_id> <기대 사건열> — watcher 전송을 최대 30초 기다린다.
    for _ in $(seq 1 120); do [ "$(events "$1")" = "$2" ] && return 0; rm -f "$srun/busy/_7__11"; sleep 0.25; done
    fail "사건열 불일치 ($1): $(events "$1") != $2"
}

# 유휴 즉시 전송
say_env "$repo_dir/bin/say" bl:0.1 "[baseline:$(mid 1):$TID] $SECRET idle" 2>"$err" || fail '즉시 전송 실패'
[ "$(events "$(mid 1)")" = 'send_requested attempt_started submit_ok' ] || fail "즉시 전송 사건: $(events "$(mid 1)")"
python3 -I - "$sev" "$(mid 1)" <<'PY' || fail '즉시 전송 필드'
import json, sys
recs = [r for r in map(json.loads, open(sys.argv[1])) if r["message_id"] == sys.argv[2]]
assert recs[0]["receiver_state"] == "idle" and recs[0]["to_role"] == "architect" and recs[0]["from_role"] is None
assert all(r["pane_id"] == "$7:%11" and r["task_id"] for r in recs)
assert recs[1]["attempt_id"] and recs[1]["attempt_id"] == recs[2]["attempt_id"]
PY
grep -qxF "[baseline:$(mid 1):" "$test_dir/sent.log" || fail '식별 접두사가 TUI로 전달되지 않음'

# busy FIFO: 큐에 넣고 유휴가 되면 watcher가 같은 message_id로 전송한다.
mkdir -p "$srun/busy"; printf 'hook\n' > "$srun/busy/_7__11"
say_env "$repo_dir/bin/say" bl:0.1 "[baseline:$(mid 2):$TID] $SECRET busy" 2>"$err" || fail 'busy 큐 전송 실패'
[ "$(events "$(mid 2)")" = 'send_requested enqueued' ] || fail "busy 사건: $(events "$(mid 2)")"
[ "$(first_field "$(mid 2)" receiver_state)" = busy ] || fail 'busy 수신 상태'
wait_events "$(mid 2)" 'send_requested enqueued attempt_started submit_ok'

# 동시 발신: 한 건만 즉시 전송하고 나머지는 큐로 간다. 레코드가 섞이지 않는다.
rm -f "$srun/busy/_7__11"
pids=()
for i in 11 12 13 14 15; do say_env "$repo_dir/bin/say" bl:0.1 "[baseline:$(mid $i):$TID] $SECRET c$i" 2>/dev/null & pids+=($!); done
for p in "${pids[@]}"; do wait "$p" || fail '동시 발신 실패'; done
for i in 11 12 13 14 15; do
    for _ in $(seq 1 120); do [[ "$(events "$(mid $i)")" == *submit_ok ]] && break; rm -f "$srun/busy/_7__11"; sleep 0.25; done
    [[ "$(events "$(mid $i)")" == *submit_ok ]] || fail "동시 발신 미전송: $i $(events "$(mid $i)")"
done
python3 -I -c 'import json,sys; [json.loads(l) for l in open(sys.argv[1])]' "$sev" || fail '동시 발신 레코드 손상'

# 즉시 전송 입력창 잔류: 시도 실패와 전달 실패만 남고 진단에 본문이 없다.
rm -f "$srun/busy/_7__11"
if say_env FAKE_CAPTURE_SCREEN="› [baseline:$(mid 3):$TID] $SECRET stuck" "$repo_dir/bin/say" bl:0.1 \
    "[baseline:$(mid 3):$TID] $SECRET stuck" 2>"$err"; then fail '잔류 전송이 성공함'; fi
[ "$(events "$(mid 3)")" = 'send_requested attempt_started attempt_failed:input_stuck delivery_failed:immediate' ] \
    || fail "잔류 사건: $(events "$(mid 3)")"

# 큐 재시도 소진: 같은 message_id로 시도마다 새 attempt_id, 본문 없는 실패 기록만 남긴다.
qfile="$srun/queue/bl_0_1"; mkdir -p "$srun/queue"
printf '0000000000000004\t\t\t%s\n' "[baseline:$(mid 4):$TID] $SECRET retry" > "$qfile"
say_env FAKE_CAPTURE_SCREEN="› [baseline:$(mid 4):$TID] $SECRET retry" "$repo_dir/bin/say" --drain-one bl:0.1 2>"$err" || true
[ "$(events "$(mid 4)")" = 'attempt_started attempt_failed:input_stuck attempt_started attempt_failed:input_stuck attempt_started attempt_failed:input_stuck delivery_failed:retries_exhausted' ] \
    || fail "재시도 사건: $(events "$(mid 4)")"
python3 -I -c 'import json,sys; r={x["attempt_id"] for x in map(json.loads, open(sys.argv[1])) if x["message_id"]==sys.argv[2] and x["event"]=="attempt_started"}; assert len(r)==3' "$sev" "$(mid 4)" \
    || fail '재시도마다 attempt_id가 새로 생기지 않음'
[ ! -e "$srun/queue/dropped.log" ] && [ ! -e "$srun/queue/failures.jsonl" ] || fail '계측 실행이 본문 실패 일지를 씀'
[ ! -s "$qfile" ] || fail '소진 항목이 큐에 남음'

# 실험 파인 교체: 큐로 보존하고 수신 상태는 unknown이다.
rm -f "$srun/busy/_7__11"
say_env FAKE_PANE_DEAD=1 "$repo_dir/bin/say" bl:0.1 "[baseline:$(mid 5):$TID] replaced pane" 2>/dev/null || fail '교체 파인 큐 실패'
[ "$(events "$(mid 5)")" = 'send_requested enqueued' ] || fail "교체 파인 사건: $(events "$(mid 5)")"
[ "$(first_field "$(mid 5)" receiver_state)" = unknown ] || fail '교체 파인 수신 상태'
sleep 0.5; rm -f "$qfile"

# 잘못된 역할 전달은 사건 없이 거부한다.
before="$(lines "$sev")"
if say_env "$repo_dir/bin/say" bl:nosuch "[baseline:$(mid 6):$TID] $SECRET" 2>"$err"; then fail '모르는 역할 전달이 성공함'; fi
[ "$(lines "$sev")" = "$before" ] || fail '모르는 역할 전달이 기록됨'

# 기록 실패와 기본 실행은 전송 흐름을 바꾸지 않는다.
broken="$test_dir/broken"; new_run "$broken"; chmod 755 "$broken"
say_env TEAM_BASELINE_DIR="$broken" "$repo_dir/bin/say" bl:0.1 "[baseline:$(mid 7):$TID] $SECRET broken" 2>/dev/null \
    || fail '기록 실패가 전송을 막음'
rm -f "$srun/busy/_7__11"
# FIFO 이벤트 파일도 전송을 멈추지 않는다(기록만 거부).
fifo_say="$test_dir/fifosay"; new_run "$fifo_say"; mkfifo -m 600 "$fifo_say/events.jsonl"
say_env TEAM_BASELINE_DIR="$fifo_say" timeout 20 "$repo_dir/bin/say" bl:0.1 "[baseline:$(mid 8):$TID] fifo" 2>/dev/null \
    || fail 'FIFO 기록 파일이 전송을 막음'
rm -f "$srun/busy/_7__11"
say_env TEAM_BASELINE_DIR= "$repo_dir/bin/say" bl:0.1 "plain message" 2>/dev/null || fail '기본 실행 전송 실패'
[ "$(lines "$sev")" = "$before" ] && [ ! -e "$broken/events.jsonl" ] || fail '계측 밖 전송이 기록됨'
grep -qxF "[baseline:$(mid 7):" "$test_dir/sent.log" || fail '기록 실패 시 메시지가 전송되지 않음'
echo "team_baseline_test: task2 ok"

# ── 9. summarize: 합성 사건으로 지연·상관관계·사용량 집계 ─────────
fixture() {
    # 사용법: fixture <실행 디렉터리> — stdin의 "ms 사건 key=value..." 줄을 mono_ns를 고정해 기록한다.
    local data; data="$(cat)"
    python3 -I -B - "$tool" "$1" "$data" <<'PY'
import importlib.util, json, os, sys
spec_ = importlib.util.spec_from_file_location("tb", sys.argv[1]); tb = importlib.util.module_from_spec(spec_); spec_.loader.exec_module(tb)
run = sys.argv[2]; spec = tb.load_run(run)
lines = sys.argv[3].splitlines()
for line in filter(None, map(str.strip, lines)):
    ms, event, *pairs = line.split()
    rec = tb.build(spec, event, dict(p.split("=", 1) for p in pairs))
    rec["mono_ns"] = int(ms) * 1_000_000
    tb.append(run, rec)
PY
}
summ() { python3 "$tool" summarize "$1" >"$out" 2>"$err" || fail "summarize 실패: $(cat "$err")"; [ ! -s "$err" ] || fail 'summarize 진단 출력'; }
has() { grep -qxF -- "$1" "$out" || { cat "$out" >&2; fail "요약에 없음: $1"; }; }
hx() { printf '%032x' "$1"; }
L='$1:%1'; A='$1:%2'
T1=$(hx 101); T2=$(hx 102)
lat="$test_dir/lat"; new_run "$lat"
# 계획의 지연 예: 발신 100(수신자 작업 중) → 유휴 180 → 수신 250 → 종료 500. lead의 병렬 턴 300~700은 업무 시간에 넣지 않는다.
fixture "$lat" <<EOF || fail "합성 사건 기록 실패"
0 setup_started
20 preflight_finished outcome=ok
40 pane_ready role=lead provider=claude pane_id=$L outcome=ok
60 pane_ready role=architect provider=codex pane_id=$A outcome=ok
70 hook_seen role=lead provider=claude pane_id=$L session_id=sess-lead-1
75 hook_seen role=architect provider=codex pane_id=$A session_id=sess-arch-1 model=gpt-x
80 task_started task_id=$T1 case_type=small_change warmth=cold
85 turn_started role=architect provider=codex pane_id=$A session_id=sess-arch-1 turn_id=turn-arch-0
100 send_requested message_id=$(hx 1) task_id=$T1 from_role=lead to_role=architect pane_id=$A receiver_state=busy
180 turn_stopped role=architect provider=codex pane_id=$A session_id=sess-arch-1 turn_id=turn-arch-0
250 turn_started role=architect provider=codex pane_id=$A session_id=sess-arch-1 turn_id=turn-arch-1 message_id=$(hx 1) task_id=$T1
300 turn_started role=lead provider=claude pane_id=$L session_id=sess-lead-1
400 usage role=architect provider=codex pane_id=$A session_id=sess-arch-1 turn_id=turn-arch-1 model=gpt-x usage_scope=attempt usage_id=usage-0001 input_tokens=100 cache_read_tokens=40 output_tokens=10
401 usage role=architect provider=codex pane_id=$A session_id=sess-arch-1 turn_id=turn-arch-1 model=gpt-x usage_scope=attempt usage_id=usage-0001 input_tokens=100 cache_read_tokens=40 output_tokens=10
450 usage role=architect provider=codex pane_id=$A session_id=sess-arch-1 turn_id=turn-arch-1 model=gpt-x usage_scope=attempt usage_id=usage-0002 input_tokens=50 output_tokens=0
500 turn_stopped role=architect provider=codex pane_id=$A session_id=sess-arch-1 turn_id=turn-arch-1
520 task_finished task_id=$T1 outcome=approved
700 turn_stopped role=lead provider=claude pane_id=$L session_id=sess-lead-1
EOF
summ "$lat"
cp "$out" "$test_dir/lat.1"
has '| 확인 유형 | 합성 |'
has '| 사전 점검 | 1/1 | 20ms | 20ms (n=1) |'
has '| 파인 준비 · architect | 1/1 | 60ms | 60ms (n=1) |'
has '| 첫 훅 · lead | 1/1 | 70ms | 70ms (n=1) |'
has '| 총 전달 | 1/1 | 150ms | 150ms (n=1) |'
has '| 유휴 후 전달 | 1/1 | 70ms | 70ms (n=1) |'
has '| 수신 턴 | 1/1 | 250ms | 250ms (n=1) |'
has '| small_change · cold | 1/1 | 440ms | 440ms (n=1) |'
has "| ${T1:0:8} | small_change | cold | approved | 440ms | 1 | 1 | 150ms | - | 150/10 |"
has '| architect | codex | 0.1.0 | gpt-x | gpt-x | medium | chatgpt |'
has '| lead | claude | 2.1.0 | claude-x | 미확인 | high | subscription |'
# 같은 usage_id의 중복 사건은 한 번만, 실패 시도 토큰은 포함, 캐시 누락은 0이 아니라 미확인.
has '| codex | attempt | 시도 2 | 150 | 40 (미확인 1) | 미확인 2 | 10 |'
has '| codex | 1/2 |'
has '| claude | 0/1 |'
summ "$lat"; cmp -s "$out" "$test_dir/lat.1" || fail '같은 입력의 요약이 다름'

# 상관관계: 오배달·중복·유실 확인·미확인, 종료 누락·세션 교체, 누적 사용량 차분.
cases="$test_dir/cases"; new_run "$cases"
fixture "$cases" <<EOF || fail "합성 사건 기록 실패"
0 setup_started
5 preflight_finished outcome=failed
10 send_requested message_id=$(hx 3) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
20 turn_started role=lead provider=claude pane_id=$L session_id=sess-lead-1 message_id=$(hx 3) task_id=$T2
30 send_requested message_id=$(hx 4) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
40 turn_started role=architect provider=codex pane_id=$A session_id=sess-arch-1 turn_id=turn-arch-4 message_id=$(hx 4) task_id=$T2
45 turn_stopped role=architect provider=codex pane_id=$A session_id=sess-arch-1 turn_id=turn-arch-4
50 turn_started role=architect provider=codex pane_id=$A session_id=sess-arch-1 turn_id=turn-arch-5 message_id=$(hx 4) task_id=$T2
60 send_requested message_id=$(hx 5) task_id=$T2 to_role=architect pane_id=$A receiver_state=busy
61 attempt_failed message_id=$(hx 5) attempt_id=$(hx 50) outcome=input_stuck
62 attempt_failed message_id=$(hx 5) attempt_id=$(hx 51) outcome=send_error
63 delivery_failed message_id=$(hx 5) task_id=$T2 to_role=architect outcome=retries_exhausted
70 send_requested message_id=$(hx 6) task_id=$T2 to_role=architect pane_id=$A receiver_state=unknown
80 manual_recovery task_id=$T2
100 turn_started role=lead provider=claude pane_id=$L session_id=sess-lead-1
110 turn_started role=lead provider=claude pane_id=$L session_id=sess-lead-1
120 turn_stopped role=lead provider=claude pane_id=$L session_id=sess-lead-1
130 turn_started role=lead provider=claude pane_id=$L session_id=sess-lead-1
135 hook_seen role=lead provider=claude pane_id=$L session_id=sess-lead-2
140 turn_stopped role=lead provider=claude pane_id=$L session_id=sess-lead-2
150 turn_interrupted role=architect provider=codex pane_id=$A session_id=sess-arch-1 turn_id=turn-arch-5
200 usage role=lead provider=claude session_id=sess-lead-1 usage_scope=session_cumulative input_tokens=100
210 usage role=lead provider=claude session_id=sess-lead-1 usage_scope=session_cumulative input_tokens=140
220 usage role=lead provider=claude session_id=sess-lead-1 usage_scope=session_cumulative input_tokens=140
230 usage role=lead provider=claude session_id=sess-lead-1 usage_scope=session_cumulative input_tokens=165
240 usage role=lead provider=claude session_id=sess-lead-2 usage_scope=session_cumulative input_tokens=300
EOF
printf '{"version":1,"event":"usage","prompt":"%s"}\nnot json %s\n' "$SECRET" "$SECRET" >> "$cases/events.jsonl"
summ "$cases"
has '| 사건 | 유효 26 · 손상 2 · 중복 0 |'
has '| 사전 점검 | 0/1 | 미확인 | 미확인 |'
grep -qF "$SECRET" "$out" && fail "요약에 원문이 남음"
for row in '| 수신 | 0 |' '| 오배달 | 1 |' '| 중복 | 1 |' '| 유실 확인 | 1 |' '| 미확인 | 1 |' \
    '| 시도 실패 · input_stuck | 1 |' '| 시도 실패 · send_error | 1 |' '| 전달 실패 · retries_exhausted | 1 |' \
    '| 수동 복구 | 1 |' '| 기동 실패 | 1 |'; do has "$row"; done
# 종료 누락 턴(100)과 세션 교체 전 턴(130)은 미연결, 오배달 턴(20)은 종료 없음.
has '| claude | 4 | 1 | 0 | 3 |'
has '| codex | 2 | 1 | 1 | 0 |'
# 누적 입력 100 → 140 → 140 → 165는 65, 기준 없는 새 세션은 미확인.
has '| claude | session_cumulative | 세션 2 | 65 (미확인 1) | 미확인 2 | 미확인 2 | 미확인 2 |'
has '| 총 전달 | 1/4 | 10ms | 10ms (n=1) |'
has '| 유휴 후 전달 | 1/4 | 10ms | 10ms (n=1) |'
# 손상 줄은 요약에 옮겨지지 않았음을 확인했으므로 원문 검사 대상에서 뺀다.
rm "$cases/events.jsonl"

# 복구 재전송·이전 턴: 실패와 수신은 같은 작업·메시지·역할이고 그 요청 시각 이후(다음 같은 요청 전)인 것만 센다.
rec="$test_dir/recovery"; new_run "$rec"
fixture "$rec" <<EOF || fail "복구 사건 기록 실패"
300 send_requested message_id=$(hx 7) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
305 delivery_failed message_id=$(hx 7) task_id=$T2 to_role=architect outcome=immediate
310 send_requested message_id=$(hx 7) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
350 delivery_failed message_id=$(hx 8) task_id=$T1 to_role=architect outcome=immediate
400 turn_started role=lead provider=claude pane_id=$L session_id=sess-lead-9 message_id=$(hx 8) task_id=$T2
410 send_requested message_id=$(hx 8) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
420 turn_started role=architect provider=codex pane_id=$A session_id=sess-arch-9 turn_id=turn-arch-9 message_id=$(hx 8) task_id=$T2
EOF
summ "$rec"
for row in '| 수신 | 1 |' '| 오배달 | 0 |' '| 유실 확인 | 1 |' '| 미확인 | 1 |'; do has "$row"; done

# 요청별 전달 계약(docs/architect-review/10_delivery-accounting.md): 분모는 send_requested 한 건씩, 결과는 키·구간으로 한 요청에만 귀속.
acct="$test_dir/acct"; new_run "$acct"
fixture "$acct" <<EOF || fail "전달 계약 사건 기록 실패"
600 send_requested message_id=$(hx 21) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
602 delivery_failed message_id=$(hx 21) task_id=$T2 to_role=architect outcome=immediate
610 send_requested message_id=$(hx 21) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
700 send_requested message_id=$(hx 22) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
702 delivery_failed message_id=$(hx 22) task_id=$T2 to_role=architect outcome=immediate
710 send_requested message_id=$(hx 22) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
740 turn_started role=architect provider=codex pane_id=$A session_id=sess-acct-1 turn_id=turn-acct-22 message_id=$(hx 22) task_id=$T2
800 send_requested message_id=$(hx 23) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
830 turn_started role=architect provider=codex pane_id=$A session_id=sess-acct-1 turn_id=turn-acct-23 message_id=$(hx 23) task_id=$T2
900 send_requested message_id=$(hx 23) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
1000 send_requested message_id=$(hx 24) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
1001 send_requested message_id=$(hx 24) task_id=$T2 to_role=lead pane_id=$L receiver_state=idle
1002 delivery_failed message_id=$(hx 24) task_id=$T2 outcome=immediate
1003 delivery_failed message_id=$(hx 24) task_id=$T1 to_role=architect outcome=immediate
1100 send_requested message_id=$(hx 25) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
1101 attempt_started message_id=$(hx 25) task_id=$T2 attempt_id=$(hx 251)
1102 attempt_failed message_id=$(hx 25) task_id=$T2 attempt_id=$(hx 251) outcome=input_stuck
1103 attempt_started message_id=$(hx 25) task_id=$T2 attempt_id=$(hx 252)
1104 attempt_failed message_id=$(hx 25) task_id=$T2 attempt_id=$(hx 252) outcome=send_error
1105 attempt_started message_id=$(hx 25) task_id=$T2 attempt_id=$(hx 253)
1130 turn_started role=architect provider=codex pane_id=$A session_id=sess-acct-1 turn_id=turn-acct-25 message_id=$(hx 25) task_id=$T2
1200 send_requested message_id=$(hx 26) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
1210 send_requested message_id=$(hx 26) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
1210 turn_started role=architect provider=codex pane_id=$A session_id=sess-acct-1 turn_id=turn-acct-26 message_id=$(hx 26) task_id=$T2
1300 send_requested message_id=$(hx 27) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
1310 send_requested message_id=$(hx 27) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
1340 turn_started role=architect provider=codex pane_id=$A session_id=sess-acct-1 turn_id=turn-acct-27 message_id=$(hx 27) task_id=$T2
1400 send_requested message_id=$(hx 28) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
1410 send_requested message_id=$(hx 28) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
1420 delivery_failed message_id=$(hx 28) task_id=$T2 to_role=architect outcome=retries_exhausted
1500 send_requested message_id=$(hx 29) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
1510 send_requested message_id=$(hx 29) task_id=$T2 to_role=architect pane_id=$A receiver_state=idle
1520 turn_started role=lead provider=claude pane_id=$L session_id=sess-acct-2 turn_id=turn-acct-29 message_id=$(hx 29) task_id=$T2
EOF
summ "$acct"
# 21: 유실·미확인 / 22: 유실·수신(재제출부터 30ms) / 23: 수신 30ms·미확인 / 24: 모호한 실패·다른 작업 실패 → 미확인 2
# 25: 큐 내부 재시도 뒤 수신 30ms(시도 실패 2) / 26: 구간 경계와 같은 시각의 수신 → 미확인 2
# 27·28·29: 결과 없는 요청 둘 뒤 수신·최종 실패·다른 역할 수신 하나 → 어느 요청 것인지 모호하므로 각각 미확인 2
has '## 전달 (요청 17건)'
for row in '| 수신 | 3 |' '| 오배달 | 0 |' '| 중복 | 0 |' '| 유실 확인 | 2 |' '| 미확인 | 12 |' \
    '| 시도 실패 · input_stuck | 1 |' '| 시도 실패 · send_error | 1 |' '| 총 전달 | 3/17 | 30ms | 30ms (n=3) |'; do has "$row"; done

# 작업 사건은 task_id가 필수다. 이미 기록된 task_id 없는 줄은 손상으로 세고 요약은 계속된다.
reject_task() { if python3 "$tool" record "$rec" "$@" >/dev/null 2>&1; then fail "task_id 없는 작업 사건 기록: $*"; fi; }
reject_task task_started case_type=small_change warmth=cold
reject_task task_finished outcome=approved
python3 -I - "$rec/events.jsonl" <<'PY'
import json, sys
path = sys.argv[1]
row = json.loads(open(path).readline())
row = {k: (v if k == "version" else None) for k, v in row.items()}
row.update(event="task_started", event_id="9" * 32, mono_ns=500, case_type="small_change")
open(path, "a").write(json.dumps(row) + "\n")
PY
summ "$rec"
has '| 사건 | 유효 7 · 손상 1 · 중복 0 |'

# FIFO 기록·명세 파일은 열 때 막히지 않고 거부한다.
fifo_run="$test_dir/fifo"; new_run "$fifo_run"; mkfifo -m 600 "$fifo_run/events.jsonl"
rc=0; timeout 10 python3 "$tool" record "$fifo_run" setup_started >/dev/null 2>&1 || rc=$?
[ "$rc" != 0 ] && [ "$rc" != 124 ] || fail "FIFO 이벤트 파일 기록이 막히거나 성공함 (rc=$rc)"
rc=0; timeout 10 python3 "$tool" summarize "$fifo_run" >/dev/null 2>&1 || rc=$?
[ "$rc" != 0 ] && [ "$rc" != 124 ] || fail "FIFO 이벤트 파일 요약이 막히거나 성공함 (rc=$rc)"
rm "$fifo_run/events.jsonl" "$fifo_run/run.json"; mkfifo -m 600 "$fifo_run/run.json"
rc=0; timeout 10 python3 "$tool" record "$fifo_run" setup_started >/dev/null 2>&1 || rc=$?
[ "$rc" != 0 ] && [ "$rc" != 124 ] || fail "FIFO 명세 파일이 막히거나 통과함 (rc=$rc)"
echo "team_baseline_test: task3 ok"

[ "$(sha256sum < "$repo_dir/team/members.conf")" = "$members_sum" ] || fail '원본 team/members.conf가 바뀜'
no_secret "$test_dir"
echo "team_baseline_test: ok"
