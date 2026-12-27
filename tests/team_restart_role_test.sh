#!/usr/bin/env bash
# team restart-role이 세션, 다른 파인을 두고 한 역할만 새 공급자로 재기동하는지 검증한다.
# 격리 경계: 전용 tmux 소켓(TMUX_TMPDIR), 임시 HOME, 임시 프로젝트. 공급자 CLI는 임시 HOME의
# ~/.local/bin 대역이다(setup-team.sh가 PATH 맨 앞에 붙이는 위치라 실제 설치본보다 먼저 해석된다).
set -uo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
bash -n "$repo_dir/setup-team.sh" && bash -n "$repo_dir/bin/team" || exit 1
# 긴 경로는 tmux 소켓 이름 제한에 걸리므로 짧은 임시 디렉터리를 쓴다.
t="$(mktemp -d /tmp/trr.XXXX)"
mkdir -p "$t/tmux" "$t/home/.local/bin" "$t/state/busy" "$t/state/say" "$t/state/queue"
cleanup() { TMUX_TMPDIR="$t/tmux" tmux kill-server 2>/dev/null || true; rm -rf "$t"; }
trap cleanup EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; tmux capture-pane -p -t rr-test:0.1 2>/dev/null | grep . | tail -5 >&2; exit 1; }
repo_conf_before="$(sha256sum "$repo_dir/team/members.conf")"

# 운영 세션과 섞이지 않도록 이 셸의 tmux 연결 정보를 모두 끊는다.
unset TMUX TMUX_PANE CODEX_HOME CLAUDE_CONFIG_DIR PROJECT_DIR
# 모의 Codex의 유니코드 프롬프트를 tmux가 그대로 보존하게 한다.
export LC_ALL=C.UTF-8
export TMUX_TMPDIR="$t/tmux" HOME="$t/home" SHELL=/bin/bash STUB_MARK="$t/stub.log"
export SAY_BUSY_DIR="$t/state/busy" SAY_REPORT_DIR="$t/state/say" SAY_QUEUE_DIR="$t/state/queue"

# 공급자, 네트워크 대역. claude는 기동 명령이면 준비 화면 문구를 찍고 대기한다.
cat > "$HOME/.local/bin/claude" <<'EOF'
#!/bin/bash
echo "claude $*" >> "$STUB_MARK"
echo "cwd $PWD" >> "$STUB_MARK"
# STUB_AUTH_FAIL이면 로그인 확인만 실패시켜 설정 편집 뒤의 기동 실패를 흉내 낸다.
[ "$*" != "auth status" ] || [ -z "${STUB_AUTH_FAIL:-}" ] || exit 1
case "$*" in *--model*) echo '? for shortcuts'; exec sleep 600 ;; esac
exit 0
EOF
# codex는 $STUB_MARK.codex-ok가 있을 때만 입력 화면을 띄우고 대기한다. $STUB_MARK.codex-fail이면 기동 화면 없이 끝난다. 실제 Codex처럼 첫 프롬프트 전에는 훅을 돌리지 않는다.
# 파인 셸은 tmux 서버 환경을 받으므로 환경 변수 대신 표시 파일로 켠다.
cat > "$HOME/.local/bin/codex" <<'EOF'
#!/bin/bash
echo "codex $*" >> "$STUB_MARK"
[ -e "$STUB_MARK.codex-ok" ] || exit 97
case "$*" in *--model*) ;; *) exit 0 ;; esac
[ ! -e "$STUB_MARK.codex-fail" ] || exit 1
stty -echo -icanon min 1
# TUI처럼 현재 화면을 다시 그려 닫힌 메뉴와 이전 입력이 캡처에 남지 않게 한다.
draw() { printf '\033[2J\033[H%s\n' "$@"; }
draw '› Ask Codex to do anything'
buf='' menu=''
while IFS= read -rsn1 ch; do
    if [ -n "$menu" ]; then
        case "$ch" in
            t) touch "$STUB_MARK.codex-hooks-trusted"; draw 'Lifecycle hooks from project' 'enter details · esc close' ;;
            $'\e') menu=''; draw '› Ask Codex to do anything' ;;
        esac
    elif [ "$ch" = $'\x15' ]; then
        buf=''
        draw '› Ask Codex to do anything'
    elif [ -z "$ch" ]; then
        if [ "$buf" = /hooks ]; then
            menu=1
            draw 'Lifecycle hooks from project  t trust all'
        elif [ -n "$buf" ]; then
            printf '%s\n' "$buf" >> "$STUB_MARK.codex-submitted"
            draw "$buf" '› Ask Codex to do anything'
        fi
        buf=''
    else
        buf+="$ch"
        draw "› $buf"
    fi
done
EOF
for n in npx git bun; do printf '#!/bin/bash\necho "%s $*" >> "$STUB_MARK"\nexit 97\n' "$n" > "$HOME/.local/bin/$n"; done
chmod +x "$HOME/.local/bin"/*

# 임시 프로젝트: 플러그인 목록이 비어 설치 단계가 외부에 나가지 않게 한다.
p="$t/proj"; mkdir -p "$p/team"
printf 'declare -A CLAUDE_PLUGIN_MARKETPLACES=()\nCLAUDE_PLUGINS=()\nCLAUDE_SKILLS=(team/skills/demo)\n' > "$p/team/config.claude.sh"
mkdir -p "$p/team/skills/demo"; echo demo > "$p/team/skills/demo/SKILL.md"
printf 'CODEX_PLUGINS=()\n' > "$p/team/config.codex.sh"
cat > "$p/team/members.conf" <<'EOF'
# 사용자 주석은 보존된다
SESSION=rr-test
  claude-sonnet-5-5|high
EOF
printf 'gpt-6.2-sol|medium\r\n' >> "$p/team/members.conf"   # CRLF 줄도 그대로 남아야 한다

# setup-team.sh가 만든 것과 같은 표시를 가진 세션을 손으로 만든다(파인마다 오래 도는 프로세스).
tmux -f /dev/null new-session -d -s rr-test -x 200 -y 50 'sleep 600'
tmux set-option -t rr-test @project "$(realpath "$p")"
for v in SAY_BUSY_DIR SAY_REPORT_DIR SAY_QUEUE_DIR; do tmux set-environment -t rr-test "$v" "${!v}"; done
roles=(claude codex)
tmux split-window -t rr-test:0 'sleep 600'; tmux select-layout -t rr-test:0 tiled
for i in 0 1; do
    tmux set-option -p -t "rr-test:0.$i" @role "${roles[$i]}"
    tmux set-option -p -t "rr-test:0.$i" @model_info old
    tmux set-option -p -t "rr-test:0.$i" @team_start_state ready
done
# 다른 역할의 생성물(런타임 지침, 소유 기록된 Codex 홈 파일)은 재기동 뒤에도 남아야 한다.
mkdir -p "$p/.team/_runtime" "$p/.team/codex/.codex-home"
echo keep > "$p/.team/_runtime/codex.prompt.md"
echo keep > "$p/.team/codex/.codex-home/AGENTS.md"
printf 'F\tAGENTS.md\t%s\n' "$(sha256sum < "$p/.team/codex/.codex-home/AGENTS.md" | cut -d' ' -f1)" > "$p/.team/codex/.codex-home/.ai-setup-owned"
panes() { tmux list-panes -t rr-test:0 -F '#{pane_index}|#{pane_id}|#{pane_pid}|#{@role}'; }
before="$(panes)"
conf_before="$(cat "$p/team/members.conf")"
run_team() { "$repo_dir/bin/team" "$@" < /dev/null 2>&1; }

# ── 1. 거부 경로는 설정, 파인을 바꾸지 않는다 ──
out="$(run_team restart-role nobody claude-sonnet-5-5 "$p")" && fail "없는 역할이 거부되지 않음"
out="$(run_team restart-role claude bad-model "$p")" && fail "모델 접두사가 없는 인자가 거부되지 않음: $out"
mkdir -p "$t/other/team"; sed 's/^SESSION=.*/SESSION=rr-absent/' "$p/team/members.conf" > "$t/other/team/members.conf"
out="$(run_team restart-role claude claude-opus-5-5 "$t/other")" && fail "실행 중이 아닌 세션이 거부되지 않음"
grep -q 'claude-sonnet-5-5' "$t/other/team/members.conf" || fail "거부된 재기동이 설정을 바꿈"
# 설정을 바꾼 뒤 setup-team.sh가 실패하면(로그인 확인 실패) 설정을 원래대로 되돌린다.
out="$(STUB_AUTH_FAIL=1 run_team restart-role claude claude-opus-5-5 "$p")" && fail "로그인 실패인데 재기동이 성공함"
grep -q '되돌렸습니다' <<< "$out" || fail "설정 복원 안내 없음: $out"
# 두 파인의 공급자는 고정이라 codex를 Claude 모델로 바꾸는 재기동은 거부하고 설정을 되돌린다.
out="$(run_team restart-role codex claude-sonnet-5-5 "$p")" && fail "공급자를 바꾸는 재기동이 거부되지 않음"
grep -q '두 줄만' <<< "$out" && [ "$(cat "$p/team/members.conf")" = "$conf_before" ] || fail "공급자 변경 거부 안내 없음 또는 설정이 바뀜: $out"
# 자기 파인은 교체하지 않는다(교체하면 실행 중인 재기동 스크립트도 죽는다).
self_pane="$(tmux display-message -p -t rr-test:0.0 '#{pane_id}')"
out="$(TMUX_PANE="$self_pane" run_team restart-role claude claude-opus-5-5 "$p")" && fail "자기 파인 재기동이 거부되지 않음"
grep -q '자기 자신을 재기동할 수 없습니다' <<< "$out" || fail "자기 파인 거부 안내 없음: $out"
[ "$(tmux show-options -pqv -t rr-test:0.0 @team_start_state)" = ready ] && [ "$(tmux show-options -pqv -t rr-test:0.0 @model_info)" = old ] \
    || fail "거부된 재기동이 파인 표시를 바꿈"
[ "$(cat "$p/team/members.conf")" = "$conf_before" ] && [ "$(panes)" = "$before" ] || fail "거부 경로가 상태를 바꿈"
ls "$p/team/" | grep -q '\.bak\.' && fail "설정 백업 파일이 남음"

# ── 2. claude를 다른 Claude 모델로 재기동 ──
out="$(run_team restart-role claude claude-opus-5-5 "$p")" || fail "재기동 실패: $out"
after="$(panes)"
[ "$(cat "$p/.claude/skills/demo/SKILL.md")" = demo ] || fail "CLAUDE_SKILLS에 적은 스킬이 연결되지 않음: $out"
# 같은 세션, 같은 파인 ID에서 대상 프로세스만 바뀌고 다른 파인은 그대로다.
[ "$(tmux list-sessions | wc -l)" -eq 1 ] || fail "세션이 새로 생기거나 사라짐"
[ "$(grep -v '|claude$' <<< "$after")" = "$(grep -v '|claude$' <<< "$before")" ] || fail "다른 파인이 바뀜: $after"
old="$(grep '|claude$' <<< "$before")" new="$(grep '|claude$' <<< "$after")"
[ "$(cut -d'|' -f1,2 <<< "$old")" = "$(cut -d'|' -f1,2 <<< "$new")" ] || fail "대상 파인 번호, ID가 바뀜"
[ "$(cut -d'|' -f3 <<< "$old")" != "$(cut -d'|' -f3 <<< "$new")" ] || fail "대상 파인 프로세스가 교체되지 않음"
[ "$(tmux show-options -pqv -t rr-test:0.0 @model_info)" = "claude-opus-5-5 high" ] || fail "@model_info 미갱신"
[ "$(tmux show-options -pqv -t rr-test:0.0 @team_receipt)" = 1 ] && [ -z "$(tmux show-options -pqv -t rr-test:0.1 @team_receipt)" ] || fail "@team_receipt 표시가 재기동 파인에만 붙지 않음"
[ "$(tmux show-options -pqv -t rr-test:0.0 @team_start_state)" = ready ] || fail "@team_start_state 미갱신"
[ "$(tmux show-options -pqv -t rr-test:0.1 @model_info)" = old ] || fail "다른 파인 표시가 바뀜"
# claude 대역이 지정 모델, effort로 프로젝트 루트(.team/<역할>이 아님)에서 떴고, codex는 호출되지 않았다.
grep -q -- '^claude --model claude-opus-5-5 --effort high ' "$STUB_MARK" || fail "claude 기동 인자 없음: $(cat "$STUB_MARK")"
[ "$(grep '^cwd ' "$STUB_MARK" | tail -1)" = "cwd $(realpath "$p")" ] || fail "claude가 프로젝트 루트에서 뜨지 않음: $(grep '^cwd ' "$STUB_MARK")"
# 스킬 링크를 제외 목록에 올리는 로컬 git 조회만 허용한다.
! grep '^\(codex\|git\|bun\) ' "$STUB_MARK" | grep -qv '^git .* rev-parse --git-path info/exclude$' || fail "다른 공급자, 네트워크 대역 호출: $(cat "$STUB_MARK")"
# 기동 때 정한 세션 ID가 인자와 기록 파일에 같이 남는다(사용량 집계용). 재기동마다 새 ID를 덧붙인다.
sid="$(grep -o -- '--session-id [0-9a-f-]*' "$STUB_MARK" | tail -1 | cut -d' ' -f2)"
[[ "$sid" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || fail "--session-id 없음: $(cat "$STUB_MARK")"
[ "$(cat "$p/.team/_runtime/claude-sessions")" = "$sid" ] || fail "세션 ID 기록 불일치: $(cat "$p/.team/_runtime/claude-sessions")"
# 설정은 대상 줄의 모델 칸만 바뀐다(앞 공백은 정리, 주석, CRLF, 다른 줄 보존).
diff <(printf '%s\n' "$conf_before") "$p/team/members.conf" > "$t/conf.diff"
[ "$(grep -c '^[<>]' "$t/conf.diff")" -eq 2 ] && grep -qx '<   claude-sonnet-5-5|high' "$t/conf.diff" \
    && grep -qx '> claude-opus-5-5|high' "$t/conf.diff" || fail "설정 변경 범위: $(cat "$t/conf.diff")"
grep -q $'^gpt-6.2-sol|medium\r$' "$p/team/members.conf" || fail "CRLF 줄이 바뀜"
# 역할 준비물: 지침, 설정 파일이 생기고, 훅은 실행 중 세션의 상태 경로를 쓴다.
[ -s "$p/.team/_runtime/claude.settings.json" ] && grep -q '0번 파인 `claude`' "$p/.team/_runtime/claude.prompt.md" || fail "역할 준비물 또는 주입할 지침 누락"
grep -qF "$t/state/busy" "$p/.team/_runtime/claude.settings.json" || fail "훅이 세션 상태 경로를 쓰지 않음"
# 기동 전 메시지가 빈 셸에 입력되지 않도록 대상 파인을 기동 유예(start) busy로 막아 두었다.
key="$(tmux display-message -p -t rr-test:0.0 '#{session_id}:#{pane_id}')"
grep -qE "^start [0-9]+:[0-9]+ [0-9]+$" "$t/state/busy/${key//[^0-9A-Za-z]/_}" || fail "대상 파인 busy 차단 없음"
# 다른 역할의 생성물은 정리되지 않았다.
[ "$(cat "$p/.team/_runtime/codex.prompt.md")" = keep ] && [ "$(cat "$p/.team/codex/.codex-home/AGENTS.md")" = keep ] || fail "다른 역할 생성물이 지워짐"

# ── 3. 모델 없이 재기동하면 설정을 바꾸지 않고 세션 ID를 덧붙인다 ──
conf_now="$(sha256sum < "$p/team/members.conf")"
out="$(run_team restart-role claude "$p")" || fail "모델 없는 재기동 실패: $out"
[ "$(sha256sum < "$p/team/members.conf")" = "$conf_now" ] || fail "모델 없는 재기동이 설정을 바꿈"
[ "$(grep -v '|claude$' <<< "$(panes)")" = "$(grep -v '|claude$' <<< "$after")" ] || fail "claude 재기동이 다른 파인을 바꿈"
[ "$(wc -l < "$p/.team/_runtime/claude-sessions")" = 2 ] && [ "$(sort -u "$p/.team/_runtime/claude-sessions" | wc -l)" = 2 ] || fail "재기동 세션 ID가 덧붙지 않음: $(cat "$p/.team/_runtime/claude-sessions")"

# ── 4. Codex 재기동: 기동 실패 파인은 유예가 지나도 큐를 보존하고, 성공하면 SessionStart 없이도 유예 뒤 큐가 흐른다 ──
touch "$STUB_MARK.codex-ok" "$STUB_MARK.codex-fail"
qf="$t/state/queue/rr_test_0_1"
out="$(run_team restart-role codex "$p")" && fail "Codex 기동 실패가 성공으로 끝남"
[ "$(tmux show-options -pqv -t rr-test:0.1 @team_start_state)" = failed ] || fail "기동 실패 파인이 failed가 아님"
key="$(tmux display-message -p -t rr-test:0.1 '#{session_id}:#{pane_id}')"; key="${key//[^0-9A-Za-z]/_}"
touch -d '-60 seconds' "$t/state/busy/$key"
printf '%s\t%s\t%s\t%s\n' 1111111111111111 codex "$(realpath "$p")" 'queued while codex started' > "$qf"
timeout 20 "$repo_dir/bin/say" --drain-one rr-test:0.1 > /dev/null 2>&1
grep -q 'queued while codex started' "$qf" || fail "기동 실패 파인에서 큐 항목이 소비됨"
! tmux capture-pane -p -t rr-test:0.1 | grep -qF 'queued while codex started' || fail "기동 실패 파인 셸에 입력됨"
rm -f "$STUB_MARK.codex-fail"
out="$(run_team restart-role codex "$p")" || fail "Codex 재기동 실패: $out"
[ -f "$STUB_MARK.codex-hooks-trusted" ] || fail "Codex 훅 신뢰 키가 메뉴에 전달되지 않음"
grep -q -- '^codex .*--model gpt-6.2-sol' "$STUB_MARK" || fail "codex 기동 인자 없음: $(cat "$STUB_MARK")"
key="$(tmux display-message -p -t rr-test:0.1 '#{session_id}:#{pane_id}')"; key="${key//[^0-9A-Za-z]/_}"
grep -qE "^start [0-9]+:[0-9]+ [0-9]+$" "$t/state/busy/$key" || fail "Codex 파인 기동 유예 표시 없음: $(cat "$t/state/busy/$key" 2>/dev/null)"
# STARTUP_GRACE(45초)가 지난 것으로 만든다. hook 표시였다면 Stop 없이 영원히 busy로 남는다.
touch -d '-60 seconds' "$t/state/busy/$key"
# 남은 항목은 재기동 뒤 drain이 띄운 watcher가 유예 만료 후 보낸다(watcher가 있으면 --drain-one은 물러난다).
timeout 20 "$repo_dir/bin/say" --drain-one rr-test:0.1 > /dev/null 2>&1
for _ in $(seq 1 100); do
    if [ ! -s "$qf" ] && [ ! -e "$qf.lock" ] &&
        grep -qF 'queued while codex started' "$STUB_MARK.codex-submitted" 2>/dev/null; then
        break
    fi
    sleep 0.2
done
[ ! -s "$qf" ] || fail "기동 유예 뒤에도 Codex 파인 큐가 막힘: $(cat "$qf")"
grep -qF 'queued while codex started' "$STUB_MARK.codex-submitted" ||
    fail "Codex 파인에 큐 항목이 제출되지 않음: $(tmux capture-pane -p -t rr-test:0.1 | grep . | tail -8)"

[ "$(sha256sum "$repo_dir/team/members.conf")" = "$repo_conf_before" ] || fail "저장소 team/members.conf가 바뀜"
echo "PASS: team_restart_role_test"
