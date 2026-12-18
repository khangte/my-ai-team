#!/bin/bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT

mkdir -p "$test_dir/bin" "$test_dir/busy" "$test_dir/report" "$test_dir/queue"

cat > "$test_dir/bin/tmux" <<'EOF'
#!/bin/bash
case "$1" in
    display-message)
        format="${*: -1}"
        case "$format" in
            '#{session_name}:#{window_index}.#{pane_index}')
                if [ -n "${FAKE_LEAD_IDLE:-}" ] && [[ " $* " == *' demo:0.0 '* ]]; then printf '%s\n' 'demo:0.0'; else printf '%s\n' 'demo:0.1'; fi ;;
            '#{session_id}:#{pane_id}')
                # team-lead(0번) 파인은 대상 파인과 busy 키가 겹치지 않도록 별도 ID를 쓴다.
                if [ -n "${FAKE_LEAD_IDLE:-}" ] && [[ " $* " == *' demo:0.0 '* ]]; then printf '%s\n' '$7:%0'; else printf '%s\n' "${FAKE_TMUX_STATE:-\$7:%11}"; fi ;;
            '#{pane_dead}') printf '%s\n' "${FAKE_PANE_DEAD:-0}" ;;
            '#{@project}') printf '%s\n' "${FAKE_PROJECT:-}" ;;
            '#{@role}') printf '%s\n' "${FAKE_ROLE:-}" ;;
            '#{pane_pid}') printf '%s\n' "${FAKE_PANE_PID:-4242}" ;;
            '#{@team_handoff}') printf '%s\n' "${FAKE_HANDOFF:-}" ;;
        esac
        ;;
    capture-pane)
        if [ -n "${FAKE_LEAD_IDLE:-}" ] && [[ " $* " == *' demo:0.0 '* ]]; then
            # 전송 실패 알림을 받는 team-lead 파인은 대상 파인의 잔류 화면과 별개로 비어 있다.
            printf '\n'
        elif [ -n "${FAKE_CAPTURE_SCREEN:-}" ]; then
            printf '%s\n' "$FAKE_CAPTURE_SCREEN"
        elif [ -n "${FAKE_CAPTURE_CREATE:-}" ]; then
            # is_busy 이후 다른 say가 busy 표시를 선점한 상황을 흉내 낸다.
            mkdir -p "$(dirname "$FAKE_CAPTURE_CREATE")"; : > "$FAKE_CAPTURE_CREATE"
        elif [ -n "${FAKE_CAPTURE_MSG:-}" ]; then
            enter_count="$(cat "$FAKE_ENTER_COUNT_FILE" 2>/dev/null || printf '0')"
            if [ "$enter_count" -lt "${FAKE_TMUX_STICKY_UNTIL:-0}" ]; then
                printf '› %s\n' "$FAKE_CAPTURE_MSG"
            fi
        else
            printf '\n'
        fi
        ;;
    send-keys)
        printf '%s\n' "$*" >> "$FAKE_TMUX_LOG"
        if [ "${*: -1}" = "Enter" ] && [ -n "${FAKE_ENTER_COUNT_FILE:-}" ]; then
            enter_count="$(cat "$FAKE_ENTER_COUNT_FILE" 2>/dev/null || printf '0')"
            printf '%s\n' "$((enter_count + 1))" > "$FAKE_ENTER_COUNT_FILE"
        fi
        ;;
    list-panes)
        case "$*" in
            *'#{@role}'*) printf '%s\n' "${FAKE_ROLE_PANES:-1 architect}" ;;
            *) printf '%s\n' "${FAKE_TITLE_PANES:-1 ARCHITECT}" ;;
        esac
        ;;
esac
EOF
chmod +x "$test_dir/bin/tmux"

export PATH="$test_dir/bin:$PATH"

# tmux 대역의 응답은 동기적이다. say 내부의 제출·재시도 간격만 줄인다.
# 테스트의 폴링과 say의 busy·락 대기는 실제 시간으로 유지한다.
export SAY_TEST_SCRIPT="$repo_dir/bin/say"
sleep() {
    if [ "$0" = "$SAY_TEST_SCRIPT" ]; then
        case "$1" in
            0.2|0.3|1) command sleep 0.01; return ;;
        esac
    fi
    command sleep "$@"
}
export -f sleep

export SAY_BUSY_DIR="$test_dir/busy"
export SAY_REPORT_DIR="$test_dir/report"
# 큐 줄 형식(id, 역할·프로젝트 대조 없음, 본문)으로 적재한다.
ql() { local i=0 b; for b; do printf '%016x\t\t\t%s\n' "$((++i))" "$b"; done; }
export SAY_QUEUE_DIR="$test_dir/queue"
export FAKE_TMUX_LOG="$test_dir/tmux.log"
export FAKE_ENTER_COUNT_FILE="$test_dir/enter-count"
# team-lead는 0번 파인이므로 실패 알림이 0번 파인(유휴)으로 간다.
export FAKE_LEAD_IDLE=1

# 역할 주소는 표시용 제목보다 pane @role을 우선한다.
FAKE_ROLE_PANES='1 architect' FAKE_TITLE_PANES='1 DISPLAY_NAME' FAKE_TMUX_STATE='$7:%10' \
    "$repo_dir/bin/say" architect 'role-addressed message'
grep -q -- '-t :0.1 -l -- role-addressed message' "$test_dir/tmux.log"

# @role이 없는 기존 pane은 이전처럼 제목으로 찾아야 한다.
FAKE_ROLE_PANES='2 ' FAKE_TITLE_PANES='2 ARCHITECT' FAKE_TMUX_STATE='$7:%9' \
    "$repo_dir/bin/say" architect 'title-fallback message'
grep -q -- '-t :0.2 -l -- title-fallback message' "$test_dir/tmux.log"

# team-lead 역할이 없으면 team-lead 주소는 알 수 없는 역할로 실패한다(별칭 없음).
! FAKE_ROLE_PANES='0 tech-writer' FAKE_TITLE_PANES='0 WRITER' "$repo_dir/bin/say" team-lead 'x' 2>/dev/null

# 이전 세대 marker는 현재 tmux 고유 ID와 키가 다르므로 전송을 막지 않는다.
touch "$test_dir/busy/_6__10"
FAKE_TMUX_STATE='$7:%11' "$repo_dir/bin/say" demo:0.1 'new generation message'
test -f "$test_dir/busy/_7__11"
test "$(grep -c 'new generation message' "$test_dir/tmux.log")" -eq 1

# TUI가 앞선 Enter들을 무시해도 say는 간격을 두고 다시 제출한다.
printf '0\n' > "$FAKE_ENTER_COUNT_FILE"
FAKE_CAPTURE_MSG='retry message' FAKE_TMUX_STICKY_UNTIL=2 \
    FAKE_TMUX_STATE='$7:%12' "$repo_dir/bin/say" demo:0.1 'retry message'
test "$(cat "$FAKE_ENTER_COUNT_FILE")" -eq 3

# 큐 전송의 첫 deliver가 실패해도 dequeue하지 않고 다음 루프에서 재시도한다.
rm -f "$test_dir/busy/_7__12"
printf '0\n' > "$FAKE_ENTER_COUNT_FILE"
ql 'queued retry message' > "$test_dir/queue/demo_0_1"
FAKE_CAPTURE_MSG='queued retry message' FAKE_TMUX_STICKY_UNTIL=5 \
    FAKE_TMUX_STATE='$7:%13' "$repo_dir/bin/say" --drain demo:0.1

for _ in $(seq 1 100); do
    [ ! -e "$test_dir/queue/demo_0_1" ] && break
    sleep 0.1
done

test ! -e "$test_dir/queue/demo_0_1"
test "$(cat "$FAKE_ENTER_COUNT_FILE")" -ge 6

# 살아 있는 owner의 lock은 오래됐더라도 회수하지 않는다.
rm -f "$test_dir/busy/_7__11"
ql 'must stay queued' > "$test_dir/queue/demo_0_1"
mkdir "$test_dir/queue/demo_0_1.lock"
printf '%s %s\n' "$$" "$(awk '{print $22}' "/proc/$$/stat")" > "$test_dir/queue/demo_0_1.lock/owner"
touch -d '10 seconds ago' "$test_dir/queue/demo_0_1.lock"
FAKE_TMUX_STATE='$7:%11' "$repo_dir/bin/say" --drain demo:0.1
sleep 0.2
test -s "$test_dir/queue/demo_0_1"
test -d "$test_dir/queue/demo_0_1.lock"
rm -f "$test_dir/queue/demo_0_1.lock/owner" "$test_dir/queue/demo_0_1"
rmdir "$test_dir/queue/demo_0_1.lock"

# PID owner가 없는 오래된 lock도 --drain이 회수하고 기존 큐만 전달한다.
ql 'queued message' > "$test_dir/queue/demo_0_1"
mkdir "$test_dir/queue/demo_0_1.lock"
touch -d '10 seconds ago' "$test_dir/queue/demo_0_1.lock"
FAKE_TMUX_STATE='$7:%11' "$repo_dir/bin/say" --drain demo:0.1

for _ in $(seq 1 50); do
    [ ! -e "$test_dir/queue/demo_0_1" ] && [ ! -e "$test_dir/queue/demo_0_1.lock" ] && break
    sleep 0.1
done

test ! -e "$test_dir/queue/demo_0_1"
test ! -e "$test_dir/queue/demo_0_1.lock"
test "$(grep -c 'queued message' "$test_dir/tmux.log")" -eq 1

# Stop 훅용 drain-one은 FIFO의 첫 메시지만 전달하고 나머지는 다음 Stop까지 보존한다.
rm -f "$test_dir/busy/_7__11"
ql 'first after stop' 'second after stop' > "$test_dir/queue/demo_0_1"
FAKE_TMUX_STATE='$7:%11' "$repo_dir/bin/say" --drain-one demo:0.1
test -s "$test_dir/queue/demo_0_1"
test "$(wc -l < "$test_dir/queue/demo_0_1")" -eq 1
test "$(sed -n '1p' "$test_dir/queue/demo_0_1")" = $'0000000000000002\t\t\tsecond after stop'
test "$(grep -c 'first after stop' "$test_dir/tmux.log")" -eq 1
test "$(grep -c 'second after stop' "$test_dir/tmux.log" || true)" -eq 0
test ! -e "$test_dir/queue/demo_0_1.lock"

# Esc 인터럽트로 Stop 훅 없이 끊긴 파인은 마커가 남아 있어도 유휴로 보고 바로 보낸다.
rm -f "$test_dir/queue/demo_0_1"
touch "$test_dir/busy/_7__14"
FAKE_CAPTURE_SCREEN=$'  ⎿  Interrupted · What should Claude do instead?\n\n> \n  ⏵⏵ bypass permissions on\n\n\n' \
    FAKE_TMUX_STATE='$7:%14' "$repo_dir/bin/say" demo:0.1 'after interrupt'
test "$(grep -c 'after interrupt' "$test_dir/tmux.log")" -eq 1
test ! -e "$test_dir/queue/demo_0_1"

# 인터럽트 문구가 남아 있어도 스피너가 돌면(새 턴 진행 중) busy로 본다.
touch "$test_dir/busy/_7__15"
ql 'wait for turn' > "$test_dir/queue/demo_0_1"
FAKE_CAPTURE_SCREEN=$'  ⎿  Interrupted · What should Claude do instead?\n> next task\n✻ Working… (3s · esc to interrupt)' \
    FAKE_TMUX_STATE='$7:%15' "$repo_dir/bin/say" --drain-one demo:0.1
test -f "$test_dir/busy/_7__15"
test "$(grep -c 'wait for turn' "$test_dir/tmux.log" || true)" -eq 0
rm -f "$test_dir/queue/demo_0_1"

# Codex의 작업 중 표시는 Claude와 같은 경과시간 형식이므로 마커를 유지한다.
touch "$test_dir/busy/_7__16"
ql 'wait for Codex turn' > "$test_dir/queue/demo_0_1"
FAKE_CAPTURE_SCREEN='• Planning work screen capture (13s • esc to interrupt)' \
    FAKE_TMUX_STATE='$7:%16' "$repo_dir/bin/say" --drain-one demo:0.1
test -f "$test_dir/busy/_7__16"
test "$(grep -c 'wait for Codex turn' "$test_dir/tmux.log" || true)" -eq 0
rm -f "$test_dir/queue/demo_0_1"

# 스피너 없는 stale 마커는 시작 유예를 넘기면 회수해 즉시 전송한다.
touch "$test_dir/busy/_7__17"
touch -d '46 seconds ago' "$test_dir/busy/_7__17"
FAKE_TMUX_STATE='$7:%17' "$repo_dir/bin/say" demo:0.1 'after stale marker'
test "$(grep -c 'after stale marker' "$test_dir/tmux.log")" -eq 1
test ! -e "$test_dir/queue/demo_0_1"

# 스피너가 아직 렌더되지 않은 시작 직후에는 마커를 유지한다.
touch "$test_dir/busy/_7__18"
ql 'within startup grace' > "$test_dir/queue/demo_0_1"
FAKE_TMUX_STATE='$7:%18' "$repo_dir/bin/say" --drain-one demo:0.1
test -f "$test_dir/busy/_7__18"
test -s "$test_dir/queue/demo_0_1"
rm -f "$test_dir/queue/demo_0_1"

# 짧은 probe는 입력창이나 Codex 안내 문구와 겹쳐도 재전송하지 않는다.
for short_msg in x 1234567; do
    FAKE_CAPTURE_SCREEN="› $short_msg" SAY_NOWAIT=1 \
        "$repo_dir/bin/say" demo:0.1 "$short_msg"
done
FAKE_CAPTURE_SCREEN=$'› Ask Codex to do anything\n  Codex footer' SAY_NOWAIT=1 \
    "$repo_dir/bin/say" demo:0.1 x

# 전송된 메시지와 일치하는 출력/안내 문구는 입력창 잔류로 오인하지 않는다.
FAKE_CAPTURE_SCREEN=$'› delivered footer message\n› \n  delivered footer message' SAY_NOWAIT=1 \
    "$repo_dir/bin/say" demo:0.1 'delivered footer message'

# 8자 이상 메시지가 마지막 입력 프롬프트에 남아 있으면 실패해야 한다.
residue_warning="say: WARNING - 'demo:0.1'에 메시지가 전달되지 않고 입력창에 남아있는 것으로 보입니다"
for prompt in '>' '›'; do
    if warning="$(FAKE_CAPTURE_SCREEN="  $prompt 12345678" SAY_NOWAIT=1 \
        "$repo_dir/bin/say" demo:0.1 '12345678' 2>&1)"; then
        printf '입력 프롬프트 잔류를 감지하지 못했습니다 (%s)\n%s\n' "$prompt" "$warning" >&2
        exit 1
    fi
    if [ "$warning" != "$residue_warning: 12345678..." ]; then
        printf '입력 잔류 경고 불일치 (%s)\n%s\n' "$prompt" "$warning" >&2
        exit 1
    fi
    test ! -e "$test_dir/busy/_7__11"
done

# 같은 내용의 연속 항목도 각각 3회까지만 시도하고 로그를 남긴 뒤 제거한다.
ql 'permanent queued failure' 'permanent queued failure' > "$test_dir/queue/demo_0_1"
retry_warning="$residue_warning: permanent queued failure..."
dropped_warning="say: WARNING - 'demo:0.1' 전송 3회 실패, 큐 항목 제거: permanent queued failure"
expected_warning="$(printf '%s\n' "$retry_warning" "$retry_warning" "$retry_warning" "$dropped_warning")"
for expected_count in 3 6; do
    if ! warning="$(FAKE_CAPTURE_SCREEN='› permanent queued failure' FAKE_TMUX_STATE='$7:%19' \
        FAKE_PROJECT="$test_dir" FAKE_ROLE=architect \
        timeout 15s "$repo_dir/bin/say" --drain-one demo:0.1 2>&1)"; then
        printf '큐 재시도 테스트 실행 실패\n%s\n' "$warning" >&2
        exit 1
    fi
    if [ "$warning" != "$expected_warning" ]; then
        printf '큐 재시도 또는 제거 경고 불일치\n%s\n' "$warning" >&2
        exit 1
    fi
    test "$(grep -c -- '-l -- permanent queued failure' "$test_dir/tmux.log")" -eq "$expected_count"
    test "$(grep -c 'permanent queued failure' "$test_dir/queue/dropped.log")" -eq "$((expected_count / 3))"
done
test ! -s "$test_dir/queue/demo_0_1"
test ! -e "$test_dir/queue/demo_0_1.lock"
journal="$test_dir/queue/failures.jsonl"
summary="$(python3 "$repo_dir/lib/team-failures.py" summary "$journal" "$test_dir" demo)"
[[ "$summary" == $'architect\t2\t'* ]]
[[ -z "$(python3 "$repo_dir/lib/team-failures.py" summary "$journal" "$test_dir/other" demo)" ]]

# 백그라운드 watcher도 상한에서 종료하고 stderr와 무관하게 폐기 로그를 보존한다.
ql 'background queued failure' > "$test_dir/queue/demo_0_1"
FAKE_CAPTURE_SCREEN='> background queued failure' FAKE_TMUX_STATE='$7:%20' \
    "$repo_dir/bin/say" --drain demo:0.1
for _ in $(seq 1 100); do
    [ ! -e "$test_dir/queue/demo_0_1" ] && [ ! -e "$test_dir/queue/demo_0_1.lock" ] && break
    sleep 0.1
done
test ! -e "$test_dir/queue/demo_0_1"
test ! -e "$test_dir/queue/demo_0_1.lock"
test "$(grep -c -- '-l -- background queued failure' "$test_dir/tmux.log")" -eq 3
grep -q 'attempts=3 message=background queued failure' "$test_dir/queue/dropped.log"

# 빈 메시지는 거부한다.
if "$repo_dir/bin/say" demo:0.1 '' 2>/dev/null; then echo '빈 메시지가 통과함'; exit 1; fi
# 첫 글자 !·/ 메시지는 입력창이 명령으로 해석하므로 거부한다.
for m in '!ls' '/tmp/plan.md 읽어'; do
    if "$repo_dir/bin/say" demo:0.1 "$m" 2>/dev/null; then echo "명령 접두 메시지가 통과함: $m"; exit 1; fi
done

# 여러 줄 메시지는 경로·URL을 보존하고 빈 줄만 제거해 한 줄로 합친다.
FAKE_TMUX_STATE='$7:%30' "$repo_dir/bin/say" demo:0.1 $'see /tmp/a.md\n\nhttps://x.io/y'
grep -qF -- '-l -- see /tmp/a.md / https://x.io/y' "$test_dir/tmux.log"

# 동시 전송 중 busy 선점에 실패하면 직접 전송하지 않고 큐에 넣는다.
rm -rf "$test_dir/busy"; rm -f "$test_dir/queue/demo_0_1"
FAKE_CAPTURE_CREATE="$test_dir/busy/_7__31" FAKE_TMUX_STATE='$7:%31' \
    "$repo_dir/bin/say" demo:0.1 'raced message xxxx' 2>/dev/null
! grep -q 'raced message xxxx' "$test_dir/tmux.log" || { echo '선점 실패 후에도 직접 전송함'; exit 1; }
grep -q 'raced message xxxx' "$test_dir/queue/demo_0_1" || { echo '선점 실패 메시지가 큐에 없음'; exit 1; }
# watcher가 test_dir 삭제 뒤 남지 않도록 종료한다.
for _ in $(seq 1 50); do [ -s "$test_dir/queue/demo_0_1.lock/owner" ] && break; sleep 0.1; done
kill "$(cut -d' ' -f1 "$test_dir/queue/demo_0_1.lock/owner")" 2>/dev/null || true
sleep 0.3
rm -rf "$test_dir/queue/demo_0_1" "$test_dir/queue/demo_0_1.lock" "$test_dir/queue/demo_0_1.oplock"

# 전송 실패 시 재시도 전에 입력창을 비운다.
FAKE_CAPTURE_SCREEN='> sticky message long enough' FAKE_TMUX_STATE='$7:%32' \
    "$repo_dir/bin/say" demo:0.1 'sticky message long enough' 2>/dev/null || true
grep -q -- 'send-keys -t demo:0.1 C-u' "$test_dir/tmux.log" || grep -q -- 'C-u' "$test_dir/tmux.log" || { echo '입력창 비우기 누락'; exit 1; }

# 기본 상태 경로는 공용 /tmp가 아닌 $HOME/.cache 아래의 사용자 전용(700) 디렉터리이며 없으면 다시 만든다.
! grep -q '/tmp/team' "$repo_dir/bin/say" "$repo_dir/setup-team.sh" || { echo '/tmp/team-* 경로가 남아 있음'; exit 1; }
xdg="$test_dir/xdg"; mkdir -p "$xdg"
( unset SAY_BUSY_DIR SAY_REPORT_DIR SAY_QUEUE_DIR
  HOME="$xdg" TMUX_PANE=%1 FAKE_TMUX_STATE='$7:%40' "$repo_dir/bin/say" demo:0.1 'private state dir message' )
test -d "$xdg/.cache/team-busy" && test "$(stat -c %a "$xdg/.cache/team-busy")" = 700 || { echo '기본 busy 경로가 사용자 전용이 아님'; exit 1; }
test -d "$xdg/.cache/team-say" || { echo '기본 report 경로 누락'; exit 1; }

# 상태 디렉터리가 사라져도 say가 다시 만들어 전송한다.
rm -rf "$xdg/.cache"
( unset SAY_BUSY_DIR SAY_REPORT_DIR SAY_QUEUE_DIR
  HOME="$xdg" TMUX_PANE=%1 FAKE_TMUX_STATE='$7:%41' "$repo_dir/bin/say" demo:0.1 'recreated state dir message' )
grep -q 'recreated state dir message' "$test_dir/tmux.log" && test -d "$xdg/.cache/team-busy" || { echo '상태 디렉터리 재생성 실패'; exit 1; }

echo 'say tests passed'

# 오래된 busy 마커라도 현재 스피너가 동작 중이면 Stop의 drain은 큐를 보존한다.
ql 'long-running turn message' > "$SAY_QUEUE_DIR/demo_0_1"
touch -d '31 minutes ago' "$SAY_BUSY_DIR/_7__33"
FAKE_CAPTURE_SCREEN='(1860s · working)' FAKE_TMUX_STATE='$7:%33' \
    timeout 5s "$repo_dir/bin/say" --drain-one demo:0.1
test -s "$SAY_QUEUE_DIR/demo_0_1"
! grep -q 'long-running turn message' "$FAKE_TMUX_LOG"

# 시작 훅으로 확인한 턴은 화면에 스피너가 없어도 시간이 지났다는 이유로 유휴가 되지 않는다.
ql 'hook-owned turn message' > "$SAY_QUEUE_DIR/demo_0_1"
printf '%s\n' hook > "$SAY_BUSY_DIR/_7__34"
touch -d '2 minutes ago' "$SAY_BUSY_DIR/_7__34"
FAKE_CAPTURE_SCREEN='working without a spinner' FAKE_TMUX_STATE='$7:%34' \
    timeout 5s "$repo_dir/bin/say" --drain-one demo:0.1
test -s "$SAY_QUEUE_DIR/demo_0_1"
if grep -q 'hook-owned turn message' "$FAKE_TMUX_LOG"; then exit 1; fi

# 종료 훅이 누락된 인터럽트는 기존 화면 신호로 복구한다.
FAKE_CAPTURE_SCREEN='Interrupted by user' FAKE_TMUX_STATE='$7:%34' \
    timeout 5s "$repo_dir/bin/say" --drain-one demo:0.1
test ! -s "$SAY_QUEUE_DIR/demo_0_1"
grep -q 'hook-owned turn message' "$FAKE_TMUX_LOG"

# 강제 종료된 파인에는 전송하지 않으며 재기동에서 처리할 수 있도록 큐를 남긴다.
ql 'preserve after pane exit' > "$SAY_QUEUE_DIR/demo_0_1"
FAKE_PANE_DEAD=1 FAKE_TMUX_STATE='$7:%34' timeout 5s "$repo_dir/bin/say" --drain-one demo:0.1
test "$(cat "$SAY_QUEUE_DIR/demo_0_1")" = $'0000000000000001\t\t\tpreserve after pane exit'
if grep -q 'preserve after pane exit' "$FAKE_TMUX_LOG"; then exit 1; fi

# ── 수신 상태·복구 (Phase 1) ─────────────────────────────────
journal="$SAY_QUEUE_DIR/failures.jsonl"; rm -f "$journal" "$SAY_QUEUE_DIR/demo_0_1"
q="$SAY_QUEUE_DIR/demo_0_1"
field() { python3 -I -c 'import json,sys; print([json.loads(l) for l in open(sys.argv[1]) if json.loads(l).get("message_id")==sys.argv[2]][int(sys.argv[3])].get(sys.argv[4]))' "$journal" "$1" "$2" "$3"; }
count_id() { grep -c "\"message_id\": \"$1\"" "$journal" 2>/dev/null || true; }

# ① 즉시 전송은 send-keys 전에 .pending(id·대상 역할·세대)을 남긴다. ③ SAY_MESSAGE_ID를 그대로 쓴다.
FAKE_ROLE=backend-developer FAKE_PANE_PID=777 SAY_MESSAGE_ID=0123456789abcdef FAKE_TMUX_STATE='$7:%50' \
    "$repo_dir/bin/say" demo:0.1 'receipt pending message'
read -r p_id p_from p_to p_gen p_sha p_epoch < "$SAY_BUSY_DIR/_7__50.pending"
[ "$p_id" = 0123456789abcdef ] && [ "$p_to" = backend-developer ] && [ "$p_gen" = 777 ] && [[ "$p_sha" =~ ^[0-9a-f]{64}$ ]] \
    || { echo "① .pending 내용 불일치: $p_id $p_from $p_to $p_gen"; exit 1; }
test "$(stat -c %a "$SAY_BUSY_DIR/_7__50.pending")" = 600
# ③ 형식이 다른 SAY_MESSAGE_ID는 큐 줄 형식을 깨므로 거부한다.
if SAY_MESSAGE_ID='bad id' FAKE_TMUX_STATE='$7:%49' "$repo_dir/bin/say" demo:0.1 'bad id message' 2>/dev/null; then
    echo '③ 잘못된 SAY_MESSAGE_ID가 통과함'; exit 1
fi

# ② 입력창 잔류(rc 2)면 .pending을 지운다.
if FAKE_CAPTURE_SCREEN='> sticky receipt message' SAY_NOWAIT=1 FAKE_TMUX_STATE='$7:%51' \
    "$repo_dir/bin/say" demo:0.1 'sticky receipt message' 2>/dev/null; then echo '② 잔류가 성공으로 처리됨'; exit 1; fi
test ! -e "$SAY_BUSY_DIR/_7__51.pending" || { echo '② 잔류 뒤 .pending이 남음'; exit 1; }

# ④ 큐에 넣는 줄은 id·역할·프로젝트·본문 4칸이다. 살아 있는 owner 락으로 watcher 기동을 막는다.
mkdir "$q.lock"; printf '%s %s\n' "$$" "$(awk '{print $22}' "/proc/$$/stat")" > "$q.lock/owner"
printf '%s\n' hook > "$SAY_BUSY_DIR/_7__52"
FAKE_ROLE=code-reviewer FAKE_PROJECT=/p SAY_MESSAGE_ID=00000000000000a4 FAKE_TMUX_STATE='$7:%52' \
    "$repo_dir/bin/say" demo:0.1 'queued four field' 2> "$test_dir/enq.err"
[ "$(cat "$q")" = $'00000000000000a4\tcode-reviewer\t/p\tqueued four field' ] || { echo "④ 큐 줄 형식 불일치: $(cat -A "$q")"; exit 1; }
grep -q 00000000000000a4 "$test_dir/enq.err" || { echo '④ 안내문에 id 없음'; exit 1; }
rm -rf "$q" "$q.lock"

# ⑤ 형식이 맞지 않는 줄은 보내지 않고 dropped.log에 남기며 큐에서 지운다.
printf '%s\n' 'legacy line body' > "$q"
if ! warning="$(FAKE_ROLE=backend-developer FAKE_PROJECT=/p FAKE_TMUX_STATE='$7:%53' \
    "$repo_dir/bin/say" --drain-one demo:0.1 2>&1)"; then
    printf '⑤ 잘못된 큐 줄 처리 실패\n%s\n' "$warning" >&2
    exit 1
fi
warning_pattern="^say: WARNING - 'demo:0\\.1' 큐 항목 [0-9a-f]{16}의 대상\\( \\)이 바뀌어 보내지 않고 실패로 기록했습니다$"
if [[ "$warning" == *$'\n'* ]] || ! grep -Eq "$warning_pattern" <<< "$warning"; then
    printf '⑤ 잘못된 큐 줄 경고 불일치\n%s\n' "$warning" >&2
    exit 1
fi
! grep -q -- 'legacy line body' "$FAKE_TMUX_LOG" || { echo '⑤ 형식 불일치 줄이 전송됨'; exit 1; }
grep -q 'malformed queue line message=legacy line body' "$SAY_QUEUE_DIR/dropped.log" || { echo '⑤ dropped.log 기록 없음'; exit 1; }
test ! -s "$q"

# ⑥ 큐 줄 역할 ≠ 파인 역할이면 보내지 않고 원래 역할로 실패 기록, 뒤 줄은 전달한다. ⑦ 프로젝트도 같다.
for c in 'role_changed:aaaaaaaaaaaaaaaa:code-reviewer:/p:for code-reviewer only' 'project_changed:cccccccccccccccc:backend-developer:/other:for other project'; do
    IFS=: read -r reason mid role proj body <<< "$c"
    printf '%s\t%s\t%s\t%s\n' "$mid" "$role" "$proj" "$body" "bbbbbbbbbbbbbbbb" backend-developer /p "after $reason ok" > "$q"
    FAKE_ROLE=backend-developer FAKE_PROJECT=/p FAKE_TMUX_STATE="\$7:%5${#reason}" "$repo_dir/bin/say" --drain-one demo:0.1 2>/dev/null
    ! grep -q -- "$body" "$FAKE_TMUX_LOG" || { echo "$reason: 다른 대상의 본문이 전송됨"; exit 1; }
    grep -q -- "-l -- after $reason ok" "$FAKE_TMUX_LOG" || { echo "$reason: 뒤 줄이 전달되지 않음"; exit 1; }
    [ "$(count_id "$mid")" = 1 ] && [ "$(field "$mid" 0 reason)" = "$reason" ] && [ "$(field "$mid" 0 role)" = "$role" ] \
        && [ "$(field "$mid" 0 attempts)" = 0 ] && [ "$(field "$mid" 0 project)" = "$proj" ] \
        || { echo "$reason: 실패 기록 불일치: $(cat "$journal")"; exit 1; }
    test ! -s "$q" || { echo "$reason: 큐가 비지 않음"; exit 1; }
    rm -f "$SAY_BUSY_DIR"/_7__5*
done

# ⑧ 3회 실패한 항목은 같은 message_id로 실패 기록이 정확히 1건, attempts=3이다.
printf '%s\t%s\t%s\t%s\n' dddddddddddddddd backend-developer /p 'sticky four field body' > "$q"
FAKE_CAPTURE_SCREEN='› sticky four field body' FAKE_ROLE=backend-developer FAKE_PROJECT=/p FAKE_TMUX_STATE='$7:%58' \
    timeout 15s "$repo_dir/bin/say" --drain-one demo:0.1 2>/dev/null
[ "$(count_id dddddddddddddddd)" = 1 ] && [ "$(field dddddddddddddddd 0 attempts)" = 3 ] \
    && [ "$(field dddddddddddddddd 0 reason)" = retries_exhausted ] || { echo "⑧ 실패 기록 불일치: $(cat "$journal")"; exit 1; }
test ! -e "$SAY_BUSY_DIR/_7__58.pending" || { echo '⑧ 실패 뒤 .pending이 남음'; exit 1; }

echo 'say receipt tests passed'

# ── 형식 기반 보고 마커·전송 실패 알림 (Phase 2) ──────────────
marker_for() { # <상태 번호> <본문> [큐 적재] — 발신 파인 %1의 마커(키는 가짜 tmux의 FAKE_TMUX_STATE)
    rm -rf "$SAY_REPORT_DIR"; rm -f "$SAY_BUSY_DIR/_7__$1"
    [ -z "${3:-}" ] || printf '%s\n' hook > "$SAY_BUSY_DIR/_7__$1"
    mkdir -p "$q.lock"; printf '%s %s\n' "$$" "$(awk '{print $22}' "/proc/$$/stat")" > "$q.lock/owner"
    TMUX_PANE=%1 FAKE_TMUX_STATE="\$7:%$1" "$repo_dir/bin/say" demo:0.1 "$2" 2>/dev/null
    rm -rf "$q" "$q.lock"
    test -e "$SAY_REPORT_DIR/_7__$1"
}
export FAKE_HANDOFF=1
! marker_for 60 '[backend-developer] Task: 3. Result: question. which file?' || { echo '①마커: question이 보고로 기록됨'; exit 1; }
! marker_for 61 '[backend-developer] Task: 3. Result: note. fyi' || { echo '①마커: note가 보고로 기록됨'; exit 1; }
! marker_for 62 '[backend-developer] Result: implemented. no task' || { echo '②마커: Task 없는 보고가 기록됨'; exit 1; }
marker_for 63 '[backend-developer] Task: 3. Result: implemented. Changed files: a' || { echo '③마커: 형식 보고에 마커 없음'; exit 1; }
marker_for 64 '[backend-developer] Task: 3. Result: implemented. queued' q || { echo '④마커: 큐 적재 보고에 마커 없음'; exit 1; }
! marker_for 65 '[backend-developer] Task: 3. Result: question. queued' q || { echo '④마커: 큐 적재 question이 기록됨'; exit 1; }
unset FAKE_HANDOFF
marker_for 66 'free form message' || { echo '⑤마커: @team_handoff 없는 파인의 마커 없음'; exit 1; }

# ⑥ 대상 backend-developer 3회 실패 → team-lead에 Delivery failed 알림(실패 ID 포함), 발신 파인(watcher의 TMUX_PANE) 마커 없음
lead_q="$SAY_QUEUE_DIR/demo_0_0"
notice_count() { cat "$FAKE_TMUX_LOG" "$lead_q" 2>/dev/null | grep -c 'Result: note. Delivery failed'; true; }
rm -rf "$SAY_REPORT_DIR" "$lead_q"; : > "$FAKE_TMUX_LOG"
printf '%s\t%s\t%s\t%s\n' eeeeeeeeeeeeeeee backend-developer /p 'Task: 7. Result: implemented. sticky notify body' > "$q"
FAKE_LEAD_IDLE=1 FAKE_ROLE_PANES='0 team-lead' FAKE_CAPTURE_SCREEN='› Task: 7. Result: implemented. sticky notify body' FAKE_ROLE=backend-developer FAKE_PROJECT=/p \
    TMUX_PANE=%1 FAKE_TMUX_STATE='$7:%67' timeout 20s "$repo_dir/bin/say" --drain-one demo:0.1 2>/dev/null
fid="$(python3 -I -c 'import json,sys; print([json.loads(l)["id"] for l in open(sys.argv[1]) if "eeeeeeeeeeeeeeee" in l][0])' "$journal")"
grep -qs -- "\[say\] Task: 7. Result: note. Delivery failed to backend-developer. Failure: $fid. Check: team failures" "$FAKE_TMUX_LOG" "$lead_q" \
    || { echo "⑥ team-lead 알림 없음: $(cat "$FAKE_TMUX_LOG" "$lead_q" 2>/dev/null)"; exit 1; }
test ! -e "$SAY_REPORT_DIR/_7__67" || { echo '⑥ 알림이 발신 파인 마커를 남김'; exit 1; }
for _ in $(seq 1 30); do [ -d "$lead_q.lock" ] || break; sleep 0.2; done

# ⑦ 대상이 team-lead면 알림 없음(Task 없는 본문은 Task: -로 알리는데 그마저 없어야 한다)
rm -f "$lead_q"; : > "$FAKE_TMUX_LOG"
printf '%s\t%s\t%s\t%s\n' ffffffffffffffff team-lead /p 'for team-lead only' > "$q"
FAKE_ROLE_PANES='0 team-lead' FAKE_ROLE=backend-developer FAKE_PROJECT=/p FAKE_TMUX_STATE='$7:%68' "$repo_dir/bin/say" --drain-one demo:0.1 2>/dev/null
[ "$(notice_count)" = 0 ] || { echo '⑦ 대상 team-lead 실패에 알림이 감'; exit 1; }

echo 'say handoff tests passed'
