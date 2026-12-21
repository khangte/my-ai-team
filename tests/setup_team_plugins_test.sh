#!/bin/bash
# setup-team.sh의 플러그인 설치 판별(프로젝트 local 범위), .team 재사용, 기동(루트 cwd, 세션 ID), 기동 대기를 모의 CLI로 검증한다.
set -euo pipefail
BUSY_STATE_DIR="/state/o'wner/busy" REPORT_STATE_DIR="/state/o'wner/say" QUEUE_STATE_DIR="/state/o'wner/queue"   # setup-team.sh 전역을 흉내 낸다

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT_DIR="$repo_dir"   # setup-team.sh 전역을 흉내 낸다
script="$repo_dir/setup-team.sh"
bash -n "$script"

source "$repo_dir/tests/lib.sh"
load_functions claude_plugin_installed codex_plugin_cache install_claude_plugins reset_generated_team_files \
    wait_claude_ready wait_for_pane start_codex_in_pane team_owned_record team_owned_adopt_identical team_owned_clean \
    say_state_exports stop_hook_cmd_for_role write_codex_role_agents shell_quote \
    child_guard_cmd start_claude_in_pane fence_strip merge_team_md _merge_team_md_src ensure_playwright_browser role_path

test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
YELLOW='' RED='' GREEN='' NC=''
sleep() { :; }
fail() { printf '실패: %s\n' "$*" >&2; exit 1; }
expect_in() { [[ "$2" == *"$1"* ]] || fail "'$1' 없음 in: $2"; }
expect_not_in() { [[ "$2" != *"$1"* ]] || fail "'$1' 있음 in: $2"; }

# ── Claude: 프로젝트 local 범위 설치 판별, 설치 ──────────────────
PROJECT_DIR="$test_dir/proj"; mkdir -p "$PROJECT_DIR"
list_json="$test_dir/list.json" calls="$test_dir/claude_calls"
claude() {
    printf '%s|%s\n' "$PWD" "$*" >> "$calls"
    case "$1 $2" in
        "plugin list") cat "$list_json" ;;
        "plugin install") return "${INSTALL_RC:-0}" ;;
        "plugin marketplace") echo 'already on disk' ;;
    esac
}
entry() { # <id> <scope> <enabled> <projectPath>
    printf '{"id":"%s","scope":"%s","enabled":%s,"projectPath":"%s"}' "$1" "$2" "$3" "$4"
}
printf '[%s,%s,%s,%s,%s]\n' \
    "$(entry ponytail@ponytail local true "$PROJECT_DIR")" \
    "$(entry caveman@caveman local false "$PROJECT_DIR")" \
    "$(entry serena@claude-plugins-official local true "$test_dir/other")" \
    "$(entry superpowers@anthropic-plugin-directory user true "")" \
    "$(entry playwright@claude-plugins-official project true "$PROJECT_DIR")" > "$list_json"
claude_plugin_installed ponytail@ponytail || fail 'local 활성 설치를 못 찾음'
! claude_plugin_installed caveman@caveman || fail '비활성 설치를 설치됨으로 봄'
! claude_plugin_installed serena@claude-plugins-official || fail '다른 프로젝트의 local 설치를 셈'
! claude_plugin_installed superpowers@anthropic-plugin-directory || fail 'user 범위 설치를 셈'
! claude_plugin_installed playwright@claude-plugins-official || fail 'project 범위 설치를 셈'
! claude_plugin_installed nothing@none || fail '없는 플러그인을 설치됨으로 봄'
echo 'not json' > "$list_json"
! claude_plugin_installed ponytail@ponytail || fail 'JSON 오류에서 설치됨으로 봄'

declare -A CLAUDE_PLUGIN_MARKETPLACES=([ponytail]=DietrichGebert/ponytail [caveman]=JuliusBrussee/caveman)
CLAUDE_PLUGINS=(ponytail@ponytail caveman@caveman superpowers@anthropic-plugin-directory)
printf '[%s]\n' "$(entry ponytail@ponytail local true "$PROJECT_DIR")" > "$list_json"
: > "$calls"
output="$(install_claude_plugins)"
expect_in 'ponytail@ponytail 이미 설치됨' "$output"
expect_in 'caveman@caveman 새로 설치됨' "$output"
expect_in 'superpowers@anthropic-plugin-directory 새로 설치됨' "$output"
! grep -q 'plugin install ponytail' "$calls" || fail '이미 설치된 플러그인을 다시 설치'
grep -qxF "$PROJECT_DIR|plugin install caveman@caveman --scope local" "$calls" || fail '프로젝트 루트에서 --scope local 설치를 호출하지 않음'
grep -qF 'plugin marketplace add JuliusBrussee/caveman' "$calls" || fail '마켓플레이스 등록 누락'
! grep -q 'marketplace add DietrichGebert' "$calls" || fail '설치된 플러그인의 마켓플레이스를 등록'

# 모두 설치돼 있으면 안내만 하고 설치, 등록을 부르지 않는다.
printf '[%s,%s,%s]\n' "$(entry ponytail@ponytail local true "$PROJECT_DIR")" "$(entry caveman@caveman local true "$PROJECT_DIR")" \
    "$(entry superpowers@anthropic-plugin-directory local true "$PROJECT_DIR")" > "$list_json"
: > "$calls"
output="$(install_claude_plugins)"
expect_not_in '새로 설치됨' "$output"
! grep -qE 'plugin (install|marketplace)' "$calls" || fail '전부 설치됐는데 설치, 등록 호출'

# 설치 실패는 경고만 하고 이어진다.
printf '[]\n' > "$list_json"
output="$(INSTALL_RC=1 install_claude_plugins 2>&1)"
expect_in 'caveman@caveman 설치 실패 (수동 확인: claude plugin install caveman@caveman --scope local)' "$output"
# 빈 목록은 오류 없이 지나간다.
CLAUDE_PLUGINS=()
( set -e; install_claude_plugins; echo after-claude ) > "$test_dir/empty_out" 2>&1 || fail '빈 CLAUDE_PLUGINS에서 비정상 종료'
grep -q after-claude "$test_dir/empty_out" || fail '빈 배열 뒤 단계가 진행되지 않음'
unset -f claude

# ── .team 재사용: 도구 소유 생성물만 지우고 사용자 항목은 보존 ───────
TEAM_SKILLS_ROOT="$test_dir/team" RUNTIME_DIR="$test_dir/team/_runtime"
BIN_DIR="$test_dir/bin" PROJECT_DIR="$test_dir/project" TEAM_DIR="$test_dir/teamdir" SESSION=s
mkdir -p "$TEAM_SKILLS_ROOT"/{dev/.codex-home/plugins/cache,rev/.codex-home,_runtime,_assets} "$TEAM_DIR"
: > "$TEAM_SKILLS_ROOT/dev/.codex-home/plugins/cache/keep"
: > "$TEAM_SKILLS_ROOT/_runtime/old.prompt.md"
printf 'id-1\n' > "$TEAM_SKILLS_ROOT/_runtime/claude-sessions"
: > "$TEAM_SKILLS_ROOT/_assets/keep"
printf 'user\n' > "$TEAM_SKILLS_ROOT/rev/.codex-home/AGENTS.md"
printf '# role\n' > "$TEAM_DIR/dev.md"
MEMBER_NAMES=(claude dev)
reset_generated_team_files
[ ! -e "$TEAM_SKILLS_ROOT/_runtime/old.prompt.md" ] || fail '_runtime 생성물 남음'
[ "$(cat "$TEAM_SKILLS_ROOT/_runtime/claude-sessions")" = id-1 ] || fail '전체 재시작이 Claude 세션 기록을 지움'
[ -e "$TEAM_SKILLS_ROOT/dev/.codex-home/plugins/cache/keep" ] || fail 'Codex 홈 캐시 삭제됨'
[ -e "$TEAM_SKILLS_ROOT/_assets/keep" ] || fail '자산 홈 삭제됨'
[ "$(cat "$TEAM_SKILLS_ROOT/rev/.codex-home/AGENTS.md")" = user ] || fail '사용자 AGENTS.md 변경됨'

# Codex 홈의 hooks.json: 새로 만들면 소유 기록에 남고, 다음 실행에서 지워진다. 프로젝트는 건드리지 않는다.
home="$TEAM_SKILLS_ROOT/dev/.codex-home"
write_codex_role_agents dev "$home" 0.1 key 2>/dev/null
[ -f "$home/hooks.json" ] && [ ! -e "$home/AGENTS.md" ] || fail 'Codex 홈에 hooks.json 미생성 또는 AGENTS.md 생성(역할 지침 주입은 없다)'
[ ! -e "$PROJECT_DIR/AGENTS.md" ] && [ ! -e "$PROJECT_DIR/.codex" ] || fail '프로젝트 루트에 Codex 파일 생성'
grep -qP '^F\thooks.json\t' "$home/.ai-setup-owned" || fail 'hooks.json 소유 기록 누락'
reset_generated_team_files
[ ! -e "$home/hooks.json" ] && [ ! -e "$home/AGENTS.md" ] || fail '만든 그대로인 생성물이 정리되지 않음'
[ ! -e "$home/.ai-setup-owned" ] || fail '소유 기록이 비워지지 않음'
[ -e "$home/plugins/cache/keep" ] || fail '정리가 설치 캐시를 지움'

# 고친 생성물은 보존한다.
write_codex_role_agents dev "$home" 0.1 key 2>/dev/null
printf '\n' >> "$home/hooks.json"
hs="$(sha256sum < "$home/hooks.json")"
reset_generated_team_files
[ "$(sha256sum < "$home/hooks.json")" = "$hs" ] || fail '고친 생성물 삭제됨'
rm -f "$home/hooks.json" "$home/.ai-setup-owned"

# 사용자가 만든 파일은 생성 단계에서도 덮어쓰지 않는다.
printf '{"hooks":"mine"}' > "$home/hooks.json"
output="$(write_codex_role_agents dev "$home" 0.1 key 2>&1)"
expect_in '기존 hooks.json이 있어' "$output"
[ "$(cat "$home/hooks.json")" = '{"hooks":"mine"}' ] || fail '생성 단계가 사용자 파일 덮어씀'
! grep -q . "$home/.ai-setup-owned" 2>/dev/null || fail '사용자 파일이 소유 기록에 들어감'
reset_generated_team_files
[ "$(cat "$home/hooks.json")" = '{"hooks":"mine"}' ] || fail '정리가 사용자 hooks.json 삭제'
rm "$home/hooks.json"

# 소유 기록만 사라진 동일 생성본은 경고 없이 재등록한다.
write_codex_role_agents dev "$home" 0.1 key 2>/dev/null
rm "$home/.ai-setup-owned"
output="$(write_codex_role_agents dev "$home" 0.1 key 2>&1)"
[ -z "$output" ] || fail "동일 생성본 재등록에 경고: $output"
grep -qP '^F\thooks.json\t' "$home/.ai-setup-owned" || fail '동일 hooks.json 소유 기록 복구 누락'
# 역할 재기동 정리는 그 역할 홈만 건드린다.
RESTART_ROLE=dev reset_generated_team_files
[ ! -e "$home/hooks.json" ] || fail '재기동 정리가 해당 역할 생성물을 남김'
[ "$(cat "$TEAM_SKILLS_ROOT/rev/.codex-home/AGENTS.md")" = user ] || fail '재기동 정리가 다른 역할을 건드림'
[ -f "$TEAM_SKILLS_ROOT/_runtime/claude-sessions" ] || fail '재기동 정리가 런타임을 지움'

# ── 기동 대기: 준비 화면 감지, 대화상자 응답, 시간 초과는 실패 ─────
screen_file="$test_dir/screen"
keys_file="$test_dir/keys"
tmux() {
    case "$1" in
        capture-pane) cat "$screen_file" ;;
        send-keys)
            echo "$*" >> "$keys_file"
            [[ "${4:-}" != "cd "* ]] || printf '%s' "$4" > "$test_dir/sent_cmd"
            if [ -n "${after_enter:-}" ] && [[ " $* " == *" Enter "* ]]; then
                printf '%s\n' "$after_enter" > "$screen_file"
                unset after_enter
            elif [[ " $* " == *" -l /hooks "* ]]; then
                printf '  › /hooks\n' > "$screen_file"
            elif [[ " $* " == *" Enter "* ]] && grep -q '/hooks' "$screen_file"; then
                printf 'Lifecycle hooks from config\n' > "$screen_file"
            elif [[ " $* " == *" Escape "* ]]; then
                printf 'Ask Codex to do anything\n' > "$screen_file"
            fi
            ;;
    esac
}
: > "$keys_file"
printf '  bypass permissions on (shift+tab to cycle)\n' > "$screen_file"
wait_claude_ready pane 5 || fail '준비 화면에서 실패'
[ ! -s "$keys_file" ] || fail '준비 화면에 불필요한 키 입력'

printf ' ❯ No, exit\n   Yes, I trust this folder\n' > "$screen_file"
after_enter='  ? for shortcuts'
wait_claude_ready pane 5 || fail '신뢰 대화상자 처리 실패'
grep -q 'Down' "$keys_file" || fail 'No, exit 기본 선택에서 Down 누락'
unset after_enter

: > "$keys_file"
# Claude 2.1.353 저장소 신뢰 대화상자
printf ' Trust this repository?\n ❯ No, exit\n   Yes, I trust this repository\n' > "$screen_file"
after_enter='  ? for shortcuts'
wait_claude_ready pane 5 || fail '저장소 신뢰 대화상자 처리 실패'
grep -q 'Down' "$keys_file" || fail '저장소 신뢰 대화상자에서 Down 누락'
unset after_enter

: > "$keys_file"
# 실측 화면(2026-12-21 비교 실행): 대문자 제목만 있고 낮은 파인이라 Yes 줄이 잘렸다
printf ' Trust this repository?\n /tmp/p/project\n Files here can run code without asking. Learn more\n ❯ No, exit\n' > "$screen_file"
after_enter='  ? for shortcuts'
wait_claude_ready pane 5 || fail '대문자 저장소 신뢰 대화상자(Yes 줄 잘림) 처리 실패'
grep -q 'Down' "$keys_file" || fail '대문자 저장소 신뢰 대화상자에서 Down 누락'
unset after_enter

: > "$keys_file"
printf ' ❯ Yes, I trust this folder\n   No, exit\n' > "$screen_file"
after_enter='  ? for shortcuts'
wait_claude_ready pane 5 || fail 'Yes 기본 선택 처리 실패'
! grep -q 'Down' "$keys_file" || fail 'Yes 기본 선택에서 Down 전송'
unset after_enter

: > "$keys_file"
# 높이 7줄 pane처럼 제목과 Yes 줄이 잘린 화면
printf '  https://code.claude.com/docs/en/security\n\n  ❯ No, disable external imports\n\n  Enter to confirm · Esc to cancel\n' > "$screen_file"
after_enter='  ? for shortcuts'
wait_claude_ready pane 5 || fail '외부 import 대화상자 처리 실패'
grep -q 'Down' "$keys_file" || fail '외부 import 대화상자에서 Down 누락'
unset after_enter

: > "$keys_file"
# 9줄 pane처럼 꼬리 상태줄이 잘리고 입력창만 보이는 화면
printf '  Claude Code v2.1.331\n  ───\n ❯ Try "fix typecheck errors"\n  ───\n' > "$screen_file"
wait_claude_ready pane 5 || fail '꼬리 상태줄이 잘린 준비 화면에서 실패'
[ ! -s "$keys_file" ] || fail '준비 화면에 불필요한 키 입력'

printf 'loading...\n' > "$screen_file"
! wait_claude_ready pane 3 || fail 'Claude 시간 초과가 성공 처리됨'


# ── 경로 직렬화: 공백, 따옴표, 달러, 백틱이 든 경로가 명령으로 평가되지 않고 argv로 전달된다 ──
fakebin="$test_dir/fakebin"; mkdir -p "$fakebin"
cat > "$fakebin/fake" <<'EOF'
#!/bin/bash
{ printf 'CALL=%s\n' "$(basename "$0")"; printf 'PWD=%s\n' "$PWD"; printf 'CODEX_HOME=%s\n' "${CODEX_HOME:-}"; printf 'ARG=%s\n' "$@"; printf -- '---\n'; } >> "$FAKE_LOG"
EOF
chmod +x "$fakebin/fake"
for n in claude codex tmux; do ln -sf fake "$fakebin/$n"; done
# 기동 함수가 command -v로 실제 CLI를 집지 않도록 앞선 구간의 claude/codex 함수 스텁을 지우고
# 모의 실행 파일을 PATH 맨 앞에 둔다. 환경의 NVM_BIN이 PATH 앞쪽에 끼면 실제 CLI가 실행될 수 있어 비운다.
unset -f claude codex
unset NVM_BIN
PATH="$fakebin:$PATH"
weird="$test_dir/owner's \"p\" \$HOME \`touch $test_dir/pwned\` sp"
PROJECT_DIR="$weird" TEAM_SKILLS_ROOT="$weird/.team" RUNTIME_DIR="$weird/.team/_runtime" TEAM_DIR="$weird/teamdir" BIN_DIR="$weird/bin" SESSION=s
mkdir -p "$BIN_DIR" "$TEAM_SKILLS_ROOT/dev/.codex-home" "$TEAM_DIR"
printf '# role\n' > "$TEAM_DIR/dev.md"
for n in say log-hook; do ln -sf "$fakebin/fake" "$BIN_DIR/$n"; done
MEMBER_NAMES=(claude dev)
pane_state_key() { printf 'key'; }
export FAKE_LOG="$test_dir/fake.log"
log_has() { grep -qxF -- "$1" "$FAKE_LOG"; }
run_sent() { ( cd /; PATH="$fakebin:$PATH" bash -c "$(cat "$test_dir/sent_cmd")" ); }
json_commands() { # <json 파일> : 모든 hook command를 NUL 구분으로 출력
    python3 -I - "$1" "${2:-claude}" <<'PY'
import json, sys
def walk(node):
    if isinstance(node, dict):
        if node.get("type") == "command":
            sys.stdout.write(node["command"] + "\0")
        for value in node.values():
            walk(value)
    elif isinstance(node, list):
        for value in node:
            walk(value)
walk(json.load(open(sys.argv[1])))
PY
}
run_hook_commands() { # <json 파일> : 각 hook command를 실제 셸로 실행한다
    local cmd
    while IFS= read -r -d '' cmd; do
        case "$cmd" in *log-hook*|*/say*) ;; *) continue ;; esac
        ( cd /; PATH="$fakebin:$PATH" bash -c "$cmd" ) >/dev/null 2>&1 || true
    done < <(json_commands "$1")
}

screen_ready='bypass permissions on'
printf '%s\n' "$screen_ready" > "$screen_file"
: > "$FAKE_LOG"
start_claude_in_pane s:0.1 claude-x dev high || fail '특수문자 경로에서 Claude 기동 실패'
bash -n <<< "$(cat "$test_dir/sent_cmd")" || fail 'Claude 기동 명령 문법 오류'
grep -qF "$fakebin/claude" "$test_dir/sent_cmd" || fail '실제 claude 경로가 명령에 들어감'
for v in BUSY REPORT QUEUE; do
    grep -qF "SAY_${v}_DIR='/state/o'\\''wner/" "$test_dir/sent_cmd" || fail "Claude 기동 명령에 SAY_${v}_DIR export 누락"
done
run_sent
log_has "CALL=claude" || fail 'Claude가 실행되지 않음'
log_has "PWD=$PROJECT_DIR" || fail 'Claude cwd가 프로젝트 루트가 아님'
log_has "ARG=$RUNTIME_DIR/dev.settings.json" || fail '--settings 경로가 argv로 전달되지 않음'
! log_has "append-system-prompt" || fail '역할 지침을 시스템 프롬프트로 주입함'
log_has "ARG=claude-x" && log_has "ARG=high" && log_has "ARG=--dangerously-skip-permissions" || fail 'Claude 옵션 전달 불일치'
[ ! -e "$test_dir/pwned" ] || fail '경로의 백틱이 명령으로 평가됨'
# 훅 JSON은 유효하고, 안의 셸 명령도 같은 경로를 인자로 전달한다.
python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$RUNTIME_DIR/dev.settings.json" || fail 'settings JSON 오류'
python3 -I -c 'import json,sys; assert json.load(open(sys.argv[1]))["skipDangerousModePermissionPrompt"] is True' "$RUNTIME_DIR/dev.settings.json" || fail '우회 모드 경고 생략 누락(낮은 pane에서 기동 멈춤)'
: > "$FAKE_LOG"
run_hook_commands "$RUNTIME_DIR/dev.settings.json"
log_has "CALL=log-hook" && log_has "ARG=dev" && log_has "ARG=$PROJECT_DIR" || fail 'Claude log-hook 인자 불일치'
log_has "CALL=say" && log_has "ARG=s:claude" || fail 'Stop 훅의 say 호출 불일치'
log_has "CALL=tmux" && log_has "ARG=run-shell" || fail 'drain tmux 호출 없음'
# 생성된 훅이 busy/보고 상태 경로(작은따옴표 포함)를 올바른 이벤트에 쓰는지 확인한다.
check_hook_state_paths() {
    python3 -I - "$1" "${2:-claude}" <<'PY' || fail "$1 훅 상태 경로 오류"
import json, sys
d = json.load(open(sys.argv[1]))["hooks"]
def cmds(ev):
    return " ".join(h["command"] for g in d.get(ev, []) for h in g["hooks"] if "command" in h)
need = {"UserPromptSubmit": ["o'\\''wner/busy", "o'\\''wner/say"], "SessionStart": ["o'\\''wner/busy"], "Stop": ["o'\\''wner/busy", "o'\\''wner/say"]}
for ev, subs in need.items():
    c = cmds(ev)
    assert c, ev + " 없음"
    for sub in subs:
        assert sub in c, (ev, sub)
    assert "queue" not in c.replace("--drain-one", "") or ev == "Stop", ev
    assert "/tmp/team" not in c, ev
# 수신 확인 훅은 계측 여부와 무관하게 UserPromptSubmit에 있고 같은 busy 경로를 쓴다.
c = cmds("UserPromptSubmit")
assert "team-receipt.py' confirm '/state/o'\\''wner/busy'" in c, c
assert "SessionEnd" not in d, "SessionEnd 훅이 있으면 /exit 뒤 큐가 셸 명령으로 입력된다"
if sys.argv[2] == "claude":
    # API 오류, 한도로 끝난 턴도 Stop과 같은 정리, drain을 거친다.
    stop = [h["command"] for g in d["Stop"] for h in g["hooks"]][-1]
    assert stop in [h["command"] for g in d.get("StopFailure", []) for h in g["hooks"]], "StopFailure에 Stop 명령 없음"
else:
    c = cmds("Interrupt")
    assert "rm -f '/state/o'\\''wner/busy/" in c and "--drain-one" in c, c
    assert "s:claude" not in c, "Interrupt가 미보고 신호를 보냄"
PY
}
check_hook_state_paths "$RUNTIME_DIR/dev.settings.json"
# tmux run-shell 인자로 넘어간 drain 명령도 BIN_DIR 경로를 올바르게 실행한다.
inner="$(awk '/^CALL=tmux/{f=1} f&&/^ARG=export PATH=.*sleep 1;/{sub(/^ARG=/,""); print; exit}' "$FAKE_LOG")"
: > "$FAKE_LOG"
grep -qF "SAY_QUEUE_DIR='/state/o'\\''wner/queue'" <<< "$inner" || fail 'drain 명령에 SAY_* export 누락'
( cd /; PATH="$fakebin:$PATH" bash -c "$inner" )
log_has "CALL=say" && log_has "ARG=--drain-one" && log_has "ARG=s:0.1" || fail 'drain-one 명령이 특수문자 BIN_DIR에서 실패'
[ ! -e "$test_dir/pwned" ] || fail '훅 명령에서 백틱이 평가됨'
grep -qF "\$'" "$RUNTIME_DIR/dev.settings.json" && fail 'POSIX 셸에서 쓸 수 없는 $'"'"' 인용 사용' || true



# 두 파인 모두 프로젝트 루트에서 뜨고, Claude는 설정 소스를 제한하지 않으며 세션 ID를 기록한다.
! grep -qF 'setting-sources' "$test_dir/sent_cmd" || fail '--setting-sources가 남음'
sid="$(grep -oE -- '--session-id [0-9a-f-]{36}' "$test_dir/sent_cmd" | head -1 | cut -d' ' -f2)"
[ -n "$sid" ] || fail '--session-id 누락'
[ "$(cat "$RUNTIME_DIR/claude-sessions")" = "$sid" ] || fail '세션 ID가 기록되지 않음'
printf '%s\n' "$screen_ready" > "$screen_file"
start_claude_in_pane s:0.1 claude-x dev high || fail '재기동 실패'
[ "$(wc -l < "$RUNTIME_DIR/claude-sessions")" = 2 ] || fail '재기동 세션 ID가 덧붙지 않음'
[ "$(sort -u "$RUNTIME_DIR/claude-sessions" | wc -l)" = 2 ] || fail '재기동이 같은 세션 ID를 씀'
python3 -I - "$RUNTIME_DIR/dev.settings.json" <<'PY2' || fail 'settings 내용 오류'
import json, sys
s = json.load(open(sys.argv[1]))
assert s["env"]["PLAYWRIGHT_MCP_HEADLESS"] == "true" and s["env"]["PLAYWRIGHT_MCP_BROWSER"] == "chromium"
assert "enabledPlugins" not in s and "extraKnownMarketplaces" not in s, "플러그인은 local 범위가 맡는다"
PY2

# 브라우저 준비는 한 번만 받고, 설치가 실패해도 기동을 막지 않는다.
(
    npx() { printf '%s\n' "$*" >> "$test_dir/npx_calls"; return "${NPX_RC:-0}"; }
    : > "$test_dir/npx_calls"; PLAYWRIGHT_BROWSER_READY=""
    out="$(ensure_playwright_browser)"
    expect_in 'Playwright 브라우저 준비됨' "$out"
    expect_in 'install-browser chrome-for-testing' "$(cat "$test_dir/npx_calls")"
    PLAYWRIGHT_BROWSER_READY=1
    expect_in '이미 준비됨' "$(ensure_playwright_browser)"
    [ "$(wc -l < "$test_dir/npx_calls")" = 1 ] || fail '브라우저를 두 번 받음'
    PLAYWRIGHT_BROWSER_READY="" NPX_RC=1
    expect_in 'Playwright 브라우저 설치 실패' "$(ensure_playwright_browser)"
)

# Codex: 실제 write_codex_role_agents와 hooks.json을 포함해 같은 검증
printf 'Ask Codex to do anything\n' > "$screen_file"
: > "$FAKE_LOG"
start_codex_in_pane s:0.1 gpt-x dev high || fail '특수문자 경로에서 Codex 기동 실패'
bash -n <<< "$(cat "$test_dir/sent_cmd")" || fail 'Codex 기동 명령 문법 오류'
grep -qF "$fakebin/codex" "$test_dir/sent_cmd" || fail '실제 codex 경로가 명령에 들어감'
run_sent
log_has "CALL=codex" || fail 'Codex가 실행되지 않음'
log_has "PWD=$PROJECT_DIR" && log_has "CODEX_HOME=$TEAM_SKILLS_ROOT/dev/.codex-home" || fail 'Codex cwd/CODEX_HOME 불일치'
log_has "ARG=$PROJECT_DIR" && log_has "ARG=--add-dir" && log_has 'ARG=model_reasoning_effort="high"' && log_has "ARG=gpt-x" || fail 'Codex 인자 전달 불일치'
log_has "ARG=--dangerously-bypass-approvals-and-sandbox" || fail '권한 모드 유지 실패'
log_has 'ARG=check_for_update_on_startup=false' || fail '업데이트 확인 비활성 인자 누락(업데이트 메뉴가 기동을 막음)'
[ ! -e "$test_dir/pwned" ] || fail 'Codex 경로의 백틱이 명령으로 평가됨'
python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$TEAM_SKILLS_ROOT/dev/.codex-home/hooks.json" || fail 'hooks.json 오류'
: > "$FAKE_LOG"
run_hook_commands "$TEAM_SKILLS_ROOT/dev/.codex-home/hooks.json"
log_has "CALL=log-hook" && log_has "ARG=dev" && log_has "ARG=$PROJECT_DIR" || fail 'Codex log-hook 인자 불일치'
log_has "CALL=say" && log_has "ARG=s:claude" || fail 'Codex Stop 훅 say 불일치'
[ ! -e "$test_dir/pwned" ] || fail 'Codex 훅에서 백틱이 평가됨'
check_hook_state_paths "$TEAM_SKILLS_ROOT/dev/.codex-home/hooks.json" codex
for d in busy say queue; do
    grep -qF -- "--add-dir '/state/o'\\''wner/$d'" "$test_dir/sent_cmd" || fail "Codex --add-dir에 $d 상태 경로 누락"
done
grep -qF "SAY_BUSY_DIR='/state/o'\\''wner/busy'" "$test_dir/sent_cmd" || fail 'Codex 기동 명령에 SAY_* export 누락'

# Codex: 준비 프롬프트 감지, 신뢰 대화상자 처리, 시간 초과 실패, /hooks 신뢰 처리 보존
PROJECT_DIR="$test_dir/project" TEAM_SKILLS_ROOT="$test_dir/team" BIN_DIR="$test_dir/bin"
write_codex_role_agents() { :; }
: > "$keys_file"
printf 'Ask Codex to do anything\n' > "$screen_file"
start_codex_in_pane s:0.1 model developer high || fail 'Codex 준비 화면에서 실패'
grep -q -- '-l /hooks' "$keys_file" || fail '/hooks 신뢰 처리 누락'

: > "$keys_file"
printf 'Do you trust the contents of this directory?\n' > "$screen_file"
after_enter='Ask Codex to do anything'
start_codex_in_pane s:0.1 model developer high || fail 'Codex 신뢰 대화상자 처리 실패'
unset after_enter

# 새 세션의 빈 셸이므로 기동 전 정리 키를 보내지 않는다(셸 rc 로딩을 끊지 않게).
! grep -qE -- ' C-c| C-l' "$keys_file" || fail '새 파인에 불필요한 정리 키 전송'

printf 'starting\n' > "$screen_file"
! start_codex_in_pane s:0.1 model developer high 2>/dev/null || fail 'Codex 시간 초과가 성공 처리됨'

# ── 상태 기반 모의 tmux: 남은 준비 화면, 지연된 기동, /hooks 입력, 메뉴 ─────
st="$test_dir/st"
tmux() {
    # 기동 단계(남은 화면, 지연 부팅, /hooks 입력, 메뉴)를 파일 상태로 흉내 내는 모의 tmux.
    local n; n=$(( $(cat "$st.n" 2>/dev/null || echo 0) + 1 ))
    case "$1" in
        capture-pane)
            echo "$n" > "$st.n"
            case "$(cat "$st.phase")" in
                flash) [ "$n" -lt 2 ] || printf '  Folder access\n› 1. Trust and continue\n  2. Quit\n' > "$screen_file"; [ "$n" -lt 2 ] || echo trust > "$st.phase" ;;
                booting) [ "$n" -lt 3 ] || { printf 'Ask Codex to do anything\n' > "$screen_file"; echo ready > "$st.phase"; echo 0 > "$st.n"; [ -z "${trust_dialog:-}" ] || echo flash > "$st.phase"; } ;;
                typed) if [ -n "${late_trust:-}" ] && [ ! -e "$st.trust_accepted" ]; then
                    printf '  › 1. Trust and continue\n  2. Back\n' > "$screen_file"
                    echo trust > "$st.phase"
                else
                    [  "$n" -lt 2 ] || { printf 'Ask Codex to do anything\n› /hooks\n' > "$screen_file"; echo shown > "$st.phase"; echo 0 > "$st.n"; }
                fi ;;
                entered) [ "$n" -lt 2 ] || { [ -n "${menu_never:-}" ] || printf 'Hooks\nLifecycle hooks from config\n' > "$screen_file"; echo menu > "$st.phase"; echo 0 > "$st.n"; } ;;
            esac
            cat "$screen_file" ;;
        send-keys)
            case "$*" in
                *" cd "*) echo booting > "$st.phase"; echo 0 > "$st.n" ;;
                *"-l /hooks"*) [ "$(cat "$st.phase")" != trust ] || echo "hooks_in_trust_dialog" >> "$st.bad"; echo typed > "$st.phase"; echo 0 > "$st.n" ;;
                *" Enter")
                    case "$(cat "$st.phase")" in
                        trust)
                            # 그려진 직후 Enter를 받지 못하는 대화상자: 첫 Enter는 무시된다.
                            if [ -n "${sticky_trust:-}" ] && [ ! -e "$st.sticky" ]; then touch "$st.sticky"; return 0; fi
                            touch "$st.trust_accepted"
                            if [ -n "${preserve_hooks:-}" ]; then
                                printf '› /hooks  view and manage lifecycle hooks\n› /hooks\n' > "$screen_file"
                                echo shown > "$st.phase"
                            else
                                printf 'Ask Codex to do anything\n' > "$screen_file"
                                echo ready > "$st.phase"
                            fi ;;
                        shown) echo entered > "$st.phase"; echo 0 > "$st.n" ;;
                        *) echo "enter_early:$(cat "$st.phase")" >> "$st.bad" ;;
                    esac ;;
                *"-l t") [ "$(cat "$st.phase")" = menu ] && touch "$st.trusted" || echo "t_early:$(cat "$st.phase")" >> "$st.bad" ;;
                *" Escape")
                    if [ -n "${post_hooks_trust:-}" ] && [ ! -e "$st.trust_accepted" ]; then
                        # 훅 메뉴를 닫은 뒤에야 폴더 신뢰 대화상자가 뜬다(실측 codex)
                        printf '  Trust this folder? Codex can read, edit, and run files here\n› 1. Trust and continue\n  2. Back to Agent Command Center\n' > "$screen_file"; echo trust > "$st.phase"
                    else printf 'Ask Codex to do anything\n' > "$screen_file"; echo ready > "$st.phase"; fi ;;
            esac ;;
    esac
}
run_stateful() {
    # 상태를 초기화하고 새 파인(빈 화면)에서 start_codex_in_pane을 실행한다.
    rm -f "$st".*; echo idle > "$st.phase"; : > "$screen_file"
    start_codex_in_pane s:0.1 model developer high 2>"$st.err"
}

run_stateful || fail '상태 기반 기동 실패'
[ ! -e "$st.bad" ] || fail "키 순서 오류: $(cat "$st.bad")"
[ -e "$st.trusted" ] || fail '지연된 /hooks 메뉴에서 t가 전송되지 않음'
[ ! -s "$st.err" ] || fail "정상 경로에 경고 출력: $(cat "$st.err")"

# 입력 화면을 잠깐 그린 뒤 새 문구의 신뢰 대화상자로 바뀌어도 /hooks를 대화상자에 보내지 않는다.
trust_dialog=1 run_stateful || fail '신뢰 대화상자 기동 실패'
[ -e "$st.trust_accepted" ] || fail '새 문구 신뢰 대화상자 미처리'
[ ! -e "$st.bad" ] || fail "신뢰 대화상자 처리 중 키 오류: $(cat "$st.bad")"
[ -e "$st.trusted" ] || fail '신뢰 대화상자 이후 훅 신뢰 누락'

late_trust=1 run_stateful || fail '늦게 뜬 폴더 신뢰 대화상자 처리 실패'
[ -e "$st.trust_accepted" ] && [ -e "$st.trusted" ] || fail '늦은 폴더 신뢰 이후 /hooks 재시도 누락'
[ ! -e "$st.bad" ] || fail "늦은 신뢰 대화상자 처리 중 키 오류: $(cat "$st.bad")"

# 폴더 신뢰 직후 빈 안내 대신 이미 입력된 /hooks가 보일 수 있다.
late_trust=1 preserve_hooks=1 run_stateful || fail '신뢰 이후 입력창에 남은 /hooks 처리 실패'
[ -e "$st.trust_accepted" ] && [ -e "$st.trusted" ] || fail '남아 있던 /hooks 메뉴 처리 누락'
[ ! -e "$st.bad" ] || fail "남아 있던 /hooks 처리 중 키 오류: $(cat "$st.bad")"

# 훅 메뉴 처리 뒤 늦게 뜬 폴더 신뢰 대화상자도 같은 기동 흐름에서 수락하고 입력 화면 복귀로 끝난다.
post_hooks_trust=1 run_stateful || fail "훅 처리 뒤 폴더 신뢰 대화상자 처리 실패: $(cat "$st.err")"
[ -e "$st.trusted" ] && [ -e "$st.trust_accepted" ] || fail '훅 처리 뒤 폴더 신뢰 미수락'
[ ! -e "$st.bad" ] || fail "훅 처리 뒤 신뢰 대화상자 키 오류: $(cat "$st.bad")"
[ "$(cat "$st.phase")" = ready ] || fail "훅 처리 뒤 입력 화면 복귀 안 됨: $(cat "$st.phase")"
[ ! -s "$st.err" ] || fail "훅 처리 뒤 신뢰 수락에 경고 출력: $(cat "$st.err")"

# 첫 Enter를 받지 못한 신뢰 대화상자는 다시 수락한다(실측: 수락 뒤에도 같은 대화상자가 남음).
sticky_trust=1 late_trust=1 run_stateful || fail "Enter를 놓친 폴더 신뢰 대화상자 처리 실패: $(cat "$st.err")"
[ -e "$st.trust_accepted" ] && [ -e "$st.trusted" ] || fail '재수락 뒤 훅 신뢰 누락'
[ ! -e "$st.bad" ] || fail "재수락 중 키 오류: $(cat "$st.bad")"

if menu_never=1 run_stateful; then fail '메뉴 미개방이 기동 성공으로 처리됨'; fi
[ ! -e "$st.trusted" ] || fail '메뉴가 안 열렸는데 t 전송'
grep -q '/hooks 메뉴 처리와 입력 화면 복귀를 확인하지 못했습니다' "$st.err" || fail '훅 신뢰 실패 경고 누락'

# ── 공통 지침 병합: 사용자 내용 보존, 재실행은 블록만 갱신 ─────────
(
    SCRIPT_DIR="$test_dir/mdsrc" PROJECT_DIR="$test_dir/mdproj"
    mkdir -p "$SCRIPT_DIR/team/common" "$PROJECT_DIR"
    printf '저장소 자체 지침\n' > "$SCRIPT_DIR/AGENTS.md"
    printf 'v1\n' > "$SCRIPT_DIR/team/common/AGENTS.md"
    printf '사용자 내용\n' > "$PROJECT_DIR/AGENTS.md"
    # AGENTS.md에는 원본 내용 대신 원본 경로를 가리키는 한 줄만 기록하고, 재실행해도 블록은 하나다.
    for _ in 1 2; do merge_team_md AGENTS.md codex "Codex 팀 공통 지침" >/dev/null; done
    [ "$(cat "$PROJECT_DIR/AGENTS.md")" = "$(printf '사용자 내용\n\n<!-- ai-setup:codex:start -->\n팀 지침: `%s/team/common/AGENTS.md`\n<!-- ai-setup:codex:end -->' "$SCRIPT_DIR")" ] || fail 'AGENTS.md 참조 줄 병합/멱등 오류'
    # 임시 디렉터리 이름에 v1이 섞일 수 있으므로 부분 문자열이 아니라 줄 전체로 본다.
    ! grep -qxF -e v1 -e '저장소 자체 지침' "$PROJECT_DIR/AGENTS.md" || fail 'AGENTS.md에 원본 내용이 병합됨'
    # 프로젝트의 team/common/AGENTS.md가 있으면 원본 대신 그 사본을 가리키고, 블록은 갱신된다.
    mkdir -p "$PROJECT_DIR/team/common"; printf 'p\n' > "$PROJECT_DIR/team/common/AGENTS.md"
    merge_team_md AGENTS.md codex x >/dev/null
    [ "$(cat "$PROJECT_DIR/AGENTS.md")" = "$(printf '사용자 내용\n\n<!-- ai-setup:codex:start -->\n팀 지침: `team/common/AGENTS.md`\n<!-- ai-setup:codex:end -->')" ] || fail '프로젝트 사본 우선 참조 오류'
    rm -rf "$PROJECT_DIR/team"
    # 끝 마커가 없으면 사용자 내용을 지우지 않고 병합을 건너뛴다.
    printf '앞\n<!-- ai-setup:codex:start -->\n사용자 뒷내용\n' > "$PROJECT_DIR/AGENTS.md"
    merge_team_md AGENTS.md codex x >/dev/null
    [ "$(cat "$PROJECT_DIR/AGENTS.md")" = "$(printf '앞\n<!-- ai-setup:codex:start -->\n사용자 뒷내용')" ] || fail '끝 마커 누락 시 내용 변경'
    # 저장소 자체(PROJECT_DIR=SCRIPT_DIR)의 AGENTS.md는 건드리지 않는다.
    ( PROJECT_DIR="$SCRIPT_DIR"; before="$(cat "$SCRIPT_DIR/AGENTS.md")"
      merge_team_md AGENTS.md codex x >/dev/null
      [ "$(cat "$SCRIPT_DIR/AGENTS.md")" = "$before" ] || fail '저장소 자체 AGENTS.md를 바꿈' )
    printf 'v2\n' > "$SCRIPT_DIR/team/common/AGENTS.md"
    # 프로젝트 AGENTS.md가 지침 원본으로의 링크면 원본에 참조 줄을 쓰지 않는다(프로젝트 사본, ai-setup 원본 둘 다).
    ( PROJECT_DIR="$test_dir/lnkp"; mkdir -p "$PROJECT_DIR/team/common"; printf 'pc\n' > "$PROJECT_DIR/team/common/AGENTS.md"
      ln -sf team/common/AGENTS.md "$PROJECT_DIR/AGENTS.md"
      merge_team_md AGENTS.md codex x >/dev/null
      [ "$(cat "$PROJECT_DIR/team/common/AGENTS.md")" = pc ] || fail '프로젝트 사본에 자기 참조를 씀'
      PROJECT_DIR="$test_dir/lnks"; mkdir -p "$PROJECT_DIR"; ln -sf "$SCRIPT_DIR/team/common/AGENTS.md" "$PROJECT_DIR/AGENTS.md"
      merge_team_md AGENTS.md codex x >/dev/null
      [ "$(cat "$SCRIPT_DIR/team/common/AGENTS.md")" = v2 ] || fail 'ai-setup 원본에 참조를 씀'
      # 외부 프로젝트의 AGENTS.md가 ai-setup 저장소 안의 다른 파일(루트 AGENTS.md)로 링크돼도 쓰지 않는다.
      PROJECT_DIR="$test_dir/lnkr"; mkdir -p "$PROJECT_DIR"; ln -sf "$SCRIPT_DIR/AGENTS.md" "$PROJECT_DIR/AGENTS.md"
      merge_team_md AGENTS.md codex x >/dev/null
      [ "$(cat "$SCRIPT_DIR/AGENTS.md")" = '저장소 자체 지침' ] || fail 'ai-setup 루트 AGENTS.md에 참조를 씀'
      # 하드 링크 별칭도 원본(두 템플릿, 루트 AGENTS.md)을 바꾸지 못한다.
      for hl in "$SCRIPT_DIR/AGENTS.md" "$SCRIPT_DIR/team/common/AGENTS.md"; do
          PROJECT_DIR="$test_dir/lnkh"; rm -rf "$PROJECT_DIR"; mkdir -p "$PROJECT_DIR"; ln "$hl" "$PROJECT_DIR/AGENTS.md"; before="$(cat "$hl")"
          merge_team_md AGENTS.md codex x >/dev/null
          [ "$(cat "$hl")" = "$before" ] || fail "하드 링크 별칭으로 $hl 을 바꿈"
      done
      PROJECT_DIR="$test_dir/lnkh2"; rm -rf "$PROJECT_DIR"; mkdir -p "$PROJECT_DIR/team/common"; printf 'pc\n' > "$PROJECT_DIR/team/common/AGENTS.md"; ln "$PROJECT_DIR/team/common/AGENTS.md" "$PROJECT_DIR/AGENTS.md"
      merge_team_md AGENTS.md codex x >/dev/null
      [ "$(cat "$PROJECT_DIR/team/common/AGENTS.md")" = pc ] || fail '하드 링크 별칭으로 프로젝트 사본을 바꿈'
      # 가리키는 원본이 없는 끊어진 링크는 건드리지 않고 실패로 돌려준다.
      PROJECT_DIR="$test_dir/lnkrel/p"; rm -rf "$test_dir/lnkrel"; mkdir -p "$PROJECT_DIR"
      rm -f "$PROJECT_DIR/AGENTS.md"; ln -s "$(realpath --relative-to="$PROJECT_DIR" "$SCRIPT_DIR")/team/other/AGENTS.md" "$PROJECT_DIR/AGENTS.md"
      merge_team_md AGENTS.md codex x >/dev/null 2>&1 && fail '무관한 끊어진 링크가 성공으로 처리됨'
      [ "$(readlink "$PROJECT_DIR/AGENTS.md")" = "$(realpath --relative-to="$PROJECT_DIR" "$SCRIPT_DIR")/team/other/AGENTS.md" ] || fail '무관한 링크를 바꿈'
      # 그 밖의 끊어진 링크 등 쓰기 실패는 성공 메시지 없이 실패로 돌려준다.
      PROJECT_DIR="$test_dir/lnkdead"; rm -rf "$PROJECT_DIR"; mkdir -p "$PROJECT_DIR"; ln -s "$test_dir/no/such/dir/AGENTS.md" "$PROJECT_DIR/AGENTS.md"
      out="$(merge_team_md AGENTS.md codex x 2>&1)" && fail '쓰기 실패인데 성공으로 반환' || true
      expect_not_in '병합${NC}' "$out"; expect_not_in ' 에 병합' "$out" )
    # import가 이미 있으면 CLAUDE.md에 같은 줄을 다시 병합하지 않는다.
    printf '@AGENTS.md\n' > "$SCRIPT_DIR/team/common/CLAUDE.md"
    printf '# CLAUDE.md\n\n@AGENTS.md\n' > "$PROJECT_DIR/CLAUDE.md"
    merge_team_md CLAUDE.md team x >/dev/null
    [ "$(cat "$PROJECT_DIR/CLAUDE.md")" = "$(printf '# CLAUDE.md\n\n@AGENTS.md')" ] || fail 'import 중복 병합'
    # 코드 펜스 안의 @AGENTS.md 예시는 활성 import가 아니므로 병합한다.
    printf '# CLAUDE.md\n\n```\n@AGENTS.md\n```\n' > "$PROJECT_DIR/CLAUDE.md"
    merge_team_md CLAUDE.md team x >/dev/null
    grep -qF '<!-- ai-setup:team:start -->' "$PROJECT_DIR/CLAUDE.md" || fail '펜스 예시를 import로 오인해 병합 생략'
    # 4중 백틱 펜스 안에 3중 백틱이 있어도 예시는 활성 import가 아니다.
    printf '# CLAUDE.md\n\n````md\n```\n@AGENTS.md\n```\n````\n' > "$PROJECT_DIR/CLAUDE.md"
    merge_team_md CLAUDE.md team x >/dev/null
    grep -qF '<!-- ai-setup:team:start -->' "$PROJECT_DIR/CLAUDE.md" || fail '중첩 펜스 예시를 import로 오인'
    # 펜스가 닫힌 뒤의 실제 import는 활성이다.
    printf '```\nx\n```\n@AGENTS.md\n' > "$PROJECT_DIR/CLAUDE.md"
    merge_team_md CLAUDE.md team x >/dev/null
    ! grep -qF 'ai-setup:team:start' "$PROJECT_DIR/CLAUDE.md" || fail '펜스 뒤 실제 import를 무시함'
    # 대상이 심볼릭 링크면 링크를 유지한 채 실제 파일에 병합하고 재실행해도 같다.
    mkdir -p "$test_dir/lnk"; printf 'real\n' > "$test_dir/lnk/real.md"
    ( PROJECT_DIR="$test_dir/lnk"; ln -sf real.md "$PROJECT_DIR/AGENTS.md"
      for _ in 1 2; do merge_team_md AGENTS.md codex x >/dev/null; done
      [ -L "$PROJECT_DIR/AGENTS.md" ] || fail '병합이 링크를 일반 파일로 바꿈'
      [ "$(grep -c 'ai-setup:codex:start' "$PROJECT_DIR/real.md")" = 1 ] || fail '링크 대상 병합이 멱등하지 않음' )
    # CLAUDE.md가 AGENTS.md로의 링크면 자기 import를 쓰지 않도록 CLAUDE.md 병합을 건너뛴다(호출부 가드와 같은 조건).
    ( PROJECT_DIR="$test_dir/lnk2"; mkdir -p "$PROJECT_DIR"; printf 'a\n' > "$PROJECT_DIR/AGENTS.md"; ln -sf AGENTS.md "$PROJECT_DIR/CLAUDE.md"
      grep -qF 'if [ "$(realpath "$PROJECT_DIR/CLAUDE.md"' "$script" || fail 'CLAUDE.md 동일 파일 가드 없음'
      [ "$(realpath "$PROJECT_DIR/CLAUDE.md")" = "$(realpath "$PROJECT_DIR/AGENTS.md")" ] )
    # 원본이 늘어도 블록 밖의 맨 @AGENTS.md 줄이 있으면 import를 중복하지 않고 블록은 갱신한다.
    printf '@AGENTS.md\n추가\n' > "$SCRIPT_DIR/team/common/CLAUDE.md"
    printf '# CLAUDE.md\n\n@AGENTS.md\n' > "$PROJECT_DIR/CLAUDE.md"
    for _ in 1 2; do merge_team_md CLAUDE.md team x >/dev/null; done
    [ "$(grep -c '^@AGENTS.md$' "$PROJECT_DIR/CLAUDE.md")" = 1 ] || fail 'import 중복'
    grep -qx '추가' "$PROJECT_DIR/CLAUDE.md" || fail '블록 내용 미갱신'
    printf '@AGENTS.md\n' > "$SCRIPT_DIR/team/common/CLAUDE.md"
    # 처음부터 만든 파일에 두 번째 병합해도 블록 내용이 비지 않는다(블록 밖이 빈 경우).
    rm -f "$PROJECT_DIR/CLAUDE.md"
    for _ in 1 2; do merge_team_md CLAUDE.md team x >/dev/null; done
    [ "$(grep -c '^@AGENTS.md$' "$PROJECT_DIR/CLAUDE.md")" = 1 ] || fail '재병합 시 블록 내용이 비었음'
    # import가 없으면 블록으로 병합한다.
    printf '# CLAUDE.md\n' > "$PROJECT_DIR/CLAUDE.md"
    merge_team_md CLAUDE.md team x >/dev/null
    grep -qF '<!-- ai-setup:team:start -->' "$PROJECT_DIR/CLAUDE.md" || fail 'import 없는 CLAUDE.md 병합 누락'
)

# Claude 전용 팀도 CLAUDE.md가 @AGENTS.md를 import하므로 AGENTS.md 병합은 공급자 블록 밖(들여쓰기 없음)에서 한 번 호출한다.
[ "$(grep -c '^merge_team_md AGENTS.md ' "$script")" = 1 ] || fail 'AGENTS.md 병합이 최상위에서 한 번 호출되지 않음'
a_line="$(grep -n '^merge_team_md AGENTS.md ' "$script" | cut -d: -f1)"
c_line="$(grep -n '^ *merge_team_md CLAUDE.md ' "$script" | cut -d: -f1)"
[ "$((a_line - c_line))" -le 4 ] || fail 'AGENTS.md 병합이 CLAUDE.md 병합과 떨어져 있음'

# ── 종료 신호: claude는 자동 보고를 생략하고, 다른 역할은 claude로 보낸다 ──
(
    SESSION=demo BIN_DIR=/b BUSY_STATE_DIR=/s REPORT_STATE_DIR=/r
    stop_hook_cmd_for_role claude 0.0 k; expect_not_in '(자동)' "$STOP_HOOK_CMD"
    stop_hook_cmd_for_role codex 0.1 k; expect_in 'demo:claude' "$STOP_HOOK_CMD"
    expect_in 'stop-children' "$STOP_HOOK_CMD"; expect_not_in 'pgrep' "$STOP_HOOK_CMD"
    # 잘못된 STOP_CHILD_MAX_AGE는 기본값으로 바뀌어 훅 구문이 깨지지 않는다.
    STOP_CHILD_MAX_AGE='1; rm -rf x )' stop_hook_cmd_for_role codex 0.1 k
    bash -n <<< "$STOP_HOOK_CMD" || fail '잘못된 STOP_CHILD_MAX_AGE가 훅 구문을 깨뜨림'
    expect_not_in 'rm -rf x' "$STOP_HOOK_CMD"
)

# ── 역할 지침 내용과 0번 파인 외 커밋 차단 ─────────────────────────
(
    BIN_DIR=/b TEAM_PATH=/usr/bin
    [ "$(role_path claude)" = /usr/bin ] || fail 'claude PATH에 guard가 있음'
    [ "$(role_path codex)" = /b/guard:/usr/bin ] || fail '팀원 PATH에 guard가 없음'
    repo="$test_dir/grepo"; git init -q "$repo"
    g() { PATH="$repo_dir/bin/guard:$PATH" git "$@"; }
    g -C "$repo" status >/dev/null || fail 'guard가 git status를 막음'
    for c in commit merge rebase cherry-pick revert am pull commit-tree; do
        ! g -C "$repo" -c user.name=x "$c" -m x 2>/dev/null || fail "guard가 git $c를 통과시킴"
    done
    [ -z "$(git -C "$repo" log --oneline 2>/dev/null)" ] || fail 'guard 우회로 커밋이 생김'
    mkdir -p "$test_dir/guard2"; cp "$repo_dir/bin/guard/git" "$test_dir/guard2/git"
    PATH="$test_dir/guard2:$repo_dir/bin/guard:$PATH" timeout 10 git -C "$repo" status >/dev/null \
        || fail 'guard 사본 둘이 PATH에 있을 때 git이 실패하거나 멈춤'
)

printf 'setup-team 플러그인, 재사용, 기동 대기 테스트 통과\n'
