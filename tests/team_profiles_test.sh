#!/usr/bin/env bash
# 기본 team/members.conf가 두 파인(claude Claude, codex Codex) 계약대로 해석되고,
# 그 밖의 구성(역할 추가, 순서 바뀜, 공급자 바뀜, 옛 MODE 키)을 로더가 거부하는지 검증한다.
set -euo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
before="$(sha256sum "$repo_dir/team/members.conf")"

parse() {
    bash -c 'source "$1/lib/setup-common.sh" && load_team_members "$2" >/dev/null 2>&1 &&
        printf "%s;%s;%s" "$SESSION" "${MEMBER_NAMES[*]}" "${MEMBER_AGENTS[*]}"' _ "$repo_dir" "$1"
}

[ "$(parse "$repo_dir/team/members.conf")" = "team1;claude codex;claude codex" ] \
    || fail "기본 구성 해석: $(parse "$repo_dir/team/members.conf")"

for bad in 'claude-sonnet-5-5|high\ngpt-6.2-sol|medium\nworker-a|claude-opus-5-5|medium' \
           'claude-sonnet-5-5|high\nclaude-opus-5-5|medium' \
           'gpt-6.2-sol|medium\nclaude-sonnet-5-5|high' \
           'claude-sonnet-5-5|high' \
           'MODE=team\nclaude-sonnet-5-5|high\ngpt-6.2-sol|medium'; do
    printf "SESSION=t\n$bad\n" > "$test_dir/bad.conf"
    ! parse "$test_dir/bad.conf" >/dev/null || fail "잘못된 구성을 받아들임: $bad"
done

# 프로젝트 team/members.conf가 있으면 저장소 기본값 대신 그것만 읽는다.
proj="$test_dir/proj"; mkdir -p "$proj/team"
printf 'SESSION=mine\nclaude-opus-5-5|high\ngpt-6.2-sol|low\n' > "$proj/team/members.conf"
[ "$(bash -c 'source "$1/lib/setup-common.sh"; team_members_file "$1" "$2"' _ "$repo_dir" "$proj")" = "$proj/team/members.conf" ] || fail '프로젝트 members.conf 우선 실패'

[ "$(sha256sum "$repo_dir/team/members.conf")" = "$before" ] || fail "저장소 team/members.conf가 바뀜"
echo "PASS: team_profiles_test"
