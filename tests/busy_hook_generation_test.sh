#!/bin/bash
# 생성된 시작과 해제 훅은 만든 시점의 서버와 파인 세대를 쓰고, 교체 전 파인의 늦은 해제는 새 파인의 busy를 지우지 않는다.
set -euo pipefail
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
source "$repo_dir/tests/lib.sh"
load_functions shell_quote say_state_exports stop_hook_cmd_for_role

mkdir -p "$t/bin" "$t/busy"
cat > "$t/bin/tmux" <<'STUB'
#!/bin/bash
[ "$1" = display-message ] && printf '900:1700000000 %s\n' "$(cat "$FAKE_PID_FILE")"
STUB
chmod +x "$t/bin/tmux"
export PATH="$t/bin:$PATH" FAKE_PID_FILE="$t/pid"
SESSION=demo BIN_DIR="$repo_dir/bin" BUSY_STATE_DIR="$t/busy" REPORT_STATE_DIR="$t/r" QUEUE_STATE_DIR="$t/q" PROJECT_DIR="$t"
m="$t/busy/K"

echo 100 > "$FAKE_PID_FILE"
stop_hook_cmd_for_role backend-developer 0.1 K
old_clear="$BUSY_CLEAR_CMD"
bash -c "$BUSY_START_CMD"
[ "$(cat "$m")" = 'hook 900:1700000000 100' ] || fail "시작 마커 세대: $(cat "$m")"
bash -c "$old_clear"; test ! -e "$m" || fail '같은 세대 해제가 마커를 지우지 않음'

# 파인 교체: 새 훅이 새 세대로 busy를 쓴 뒤 이전 파인의 해제가 늦게 돈다.
echo 200 > "$FAKE_PID_FILE"
stop_hook_cmd_for_role backend-developer 0.1 K
bash -c "$BUSY_START_CMD"
bash -c "$old_clear"
[ "$(cat "$m")" = 'hook 900:1700000000 200' ] || fail '이전 파인의 늦은 해제가 새 busy를 지움'
# 세대 없는 이전 형식 마커와 say 마커는 해제된다.
printf 'say 900:1700000000 200\n' > "$m"; bash -c "$BUSY_CLEAR_CMD"; test ! -e "$m" || fail 'say 마커 미해제'
printf 'start\n' > "$m"; bash -c "$old_clear"; test ! -e "$m" || fail '세대 없는 마커 미해제'

# Stop: 참고 알림만 받은 턴은 미보고 신호를 보내지 않고, 일반 요청 턴은 보낸다. 둘 다 원장에 종료를 남긴다.
mkdir -p "$t/fake/bin"; ln -s "$repo_dir/lib" "$t/fake/lib"
printf '#!/bin/bash\necho "$*" >> %q\n' "$t/said" > "$t/fake/bin/say"
printf '#!/bin/bash\nexit 1\n' > "$t/fake/bin/stop-children"
printf '#!/bin/bash\n[ "$1" = display-message ] && printf "900:1700000000 %%s\\n" "$(cat "$FAKE_PID_FILE")"; exit 0\n' > "$t/bin/tmux"
chmod +x "$t/fake/bin/"*
BIN_DIR="$t/fake/bin" stop_hook_cmd_for_role backend-developer 0.1 K
printf '7777777777777777 note\n' > "$t/busy/K.turn"
bash -c "$STOP_HOOK_CMD"
[ ! -s "$t/said" ] || fail "note 턴에 미보고 신호를 보냄: $(cat "$t/said")"
printf '8888888888888888 -\n' > "$t/busy/K.turn"
bash -c "$STOP_HOOK_CMD"
grep -q '응답 종료' "$t/said" || fail '일반 요청 턴에 미보고 신호 없음'
[ "$(grep -c '"finished"' "$t/busy/events.jsonl")" = 2 ] || fail '종료 이벤트 수'
echo 'PASS: busy_hook_generation_test'
