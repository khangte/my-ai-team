#!/usr/bin/env bash
# team/members.conf 2필드 파싱 계약(lib/setup-common.sh)을 검증한다.
set -u

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
failed=0
# 음성 기동 검사의 경계: 전용 tmux 소켓, 임시 HOME, 즉시 실패하는 공급자 대역.
# 대역은 export한 Bash 함수다. setup-team.sh가 PATH 앞에 실제 설치 경로를 붙여도 함수가 PATH보다 먼저 해석된다.
# 검증이 회귀해 공급자 단계까지 가도 실제 로그인, 인증 대신 대역이 표시를 남기고 실패한다.
mkdir -p "$test_dir/tmux" "$test_dir/home"
export STUB_MARK="$test_dir/provider-called"
claude() { echo claude >> "$STUB_MARK"; return 97; }
codex() { echo codex >> "$STUB_MARK"; return 97; }
rtk() { echo rtk >> "$STUB_MARK"; return 97; }
export -f claude codex rtk

run_setup() {
    # 격리 환경(전용 소켓, 임시 HOME, 공급자 홈 해제, 입력 없음)에서 setup-team.sh를 실행한다. 사용법: run_setup <프로젝트>
    env -u TMUX -u TMUX_PANE -u CODEX_HOME -u CLAUDE_CONFIG_DIR TMUX_TMPDIR="$test_dir/tmux" HOME="$test_dir/home" \
        bash "$repo_dir/setup-team.sh" "$1" 2>&1 < /dev/null
}

parse_lead() {
    # claude 줄을 인자로 교체한 members.conf를 읽어 agent/model/effort를 출력한다.
    awk -v r="$1" '/^claude-/ { print r; next } { print }' "$repo_dir/team/members.conf" > "$test_dir/members.conf"
    bash -c 'source "$1/lib/setup-common.sh" && load_team_members "$2" && echo "${MEMBER_AGENTS[0]}/${SPEC_MEMBER_MODELS[0]}/${SPEC_MEMBER_REASONING_EFFORTS[0]}"' _ "$repo_dir" "$test_dir/members.conf"
}

expect() {
    # 항목의 파싱 결과가 기대값과 다르면 실패로 기록한다.
    local actual
    actual="$(parse_lead "$1" 2>/dev/null)"
    [ "$actual" = "$2" ] || { echo "FAIL: '$1' → '$actual' (기대: '$2')"; failed=1; }
}

expect_rejected() {
    # 항목이 경고 없이 넘어가거나 설정 로드를 실패시키지 않으면 실패로 기록한다.
    local err
    err="$(parse_lead "$1" 2>&1 >/dev/null)" && { echo "FAIL: '$1'이 거부되지 않음"; failed=1; }
    [ -n "$err" ] || { echo "FAIL: '$1' 경고 없음"; failed=1; }
}

expect_setup_stops() {
    # 프로젝트 team/ 파일($1) 내용($2)으로 setup-team.sh를 돌려 기대 경고($3)와 함께 멈추는지 검사한다.
    local project="$test_dir/project" out
    rm -rf "$project"; mkdir -p "$project/team"
    printf '%s\n' "$2" > "$project/team/$1"
    shift
    rm -f "$STUB_MARK"
    out="$(run_setup "$project")" && { echo "FAIL: setup-team이 멈추지 않음: $1"; failed=1; }
    grep -qF "$2" <<< "$out" || { echo "FAIL: 경고 '$2' 없음: $out"; failed=1; }
    [ ! -e "$STUB_MARK" ] || { echo "FAIL: 검증 전에 공급자 CLI에 도달: $1"; failed=1; }
}

# 기본 구성의 세션, 파인 이름, 공급자와 프로젝트 members.conf 우선.
actual="$(bash -c 'source "$1/lib/setup-common.sh" && load_team_members "$1/team/members.conf" && echo "$SESSION;${MEMBER_NAMES[*]};${MEMBER_AGENTS[*]}"' _ "$repo_dir")"
[ "$actual" = "team1;claude codex;claude codex" ] || { echo "FAIL: 기본 구성 해석: $actual"; failed=1; }
mkdir -p "$test_dir/proj/team"; : > "$test_dir/proj/team/members.conf"
[ "$(bash -c 'source "$1/lib/setup-common.sh" && team_members_file "$1" "$2"' _ "$repo_dir" "$test_dir/proj")" = "$test_dir/proj/team/members.conf" ] \
    || { echo "FAIL: 프로젝트 members.conf 우선 실패"; failed=1; }

expect "claude-sonnet-5-5|high" "claude/claude-sonnet-5-5/high"
expect_rejected "gpt-6.1-sol|medium"             # claude는 Claude 고정
expect "claude-sonnet-5-5|" "claude/claude-sonnet-5-5/"   # effort 빈 값 허용

expect_rejected "sonnet|high"
expect_rejected "claude|high"                            # 모델 ID 없이 공급자만
expect_rejected "codex|medium"
expect_rejected "|medium"
expect_rejected "claude|claude-sonnet-5-5|high"          # 옛 3필드(역할 칸)
expect_rejected "claude-sonnet-5-5"               # 필드 부족
expect_rejected "claude-sonnet-5-5|high|"         # 필드 초과
expect_rejected "claude-sonnet-5-5|fast"

expect "  claude-sonnet-5-5|high  "$'\r' "claude/claude-sonnet-5-5/high"   # 앞뒤 공백, CRLF

team_lead='claude-sonnet-5-5|high'
reviewer='gpt-6.2-sol|medium'
expect_setup_stops members.conf "$team_lead"$'\n'"$reviewer" 'SESSION이 비어'
expect_setup_stops members.conf 'SESSION=s' '두 줄만'
expect_setup_stops members.conf "SESSION=s"$'\n'"$team_lead" '두 줄만'
expect_setup_stops members.conf "SESSION=s"$'\n'"$team_lead"$'\n'"$team_lead" '두 줄만'
expect_setup_stops members.conf "SESSION=s"$'\n'"MODE=team"$'\n'"$team_lead"$'\n'"$reviewer" 'MEMBERS 형식 오류'   # 옛 MODE 키는 받지 않는다

expect_setup_stops members.conf "SESSION=s"$'\n'"$reviewer"$'\n'"$team_lead" 'claude'                       # 순서 바뀜
expect_setup_stops members.conf "SESSION=s"$'\n'"$team_lead"$'\n'"$reviewer"$'\n'"$team_lead" '두 줄만'   # 세 번째 줄

# 대조군: 유효한 설정은 검증을 지나 공급자 단계에서 대역에 막혀야 한다(PATH 재구성 뒤에도 대역이 해석됨을 확인).
rm -rf "$test_dir/project" "$STUB_MARK"; mkdir -p "$test_dir/project/team"
printf 'SESSION=s\n%s\n%s\n' "$team_lead" "$reviewer" > "$test_dir/project/team/members.conf"
run_setup "$test_dir/project" > /dev/null && { echo "FAIL: 대역 상태에서 기동이 성공함"; failed=1; }
grep -qx claude "$STUB_MARK" 2>/dev/null || { echo "FAIL: PATH 재구성 뒤 claude 대역이 해석되지 않음"; failed=1; }

[ "$failed" -eq 0 ] && echo "PASS: config_members_test"
exit "$failed"
