#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$repo_dir/tests/lib.sh"
load_functions link_skills link_skill git_exclude_add
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
PROJECT_DIR="$test_dir/my proj"
YELLOW='' NC=''
fail() { echo "실패: $*" >&2; exit 1; }
mkdir -p "$PROJECT_DIR/team/skills/local" "$test_dir/ext/health" "$test_dir/ext/empty"
git -C "$PROJECT_DIR" init -q
echo local > "$PROJECT_DIR/team/skills/local/SKILL.md"
echo health > "$test_dir/ext/health/SKILL.md"
dest="$PROJECT_DIR/.claude/skills" exclude="$PROJECT_DIR/.git/info/exclude"

# 절대 경로와 프로젝트 기준 상대 경로를 연결하고, SKILL.md가 없는 폴더는 경고 후 건너뛴다.
err="$(link_skills "$dest" "$test_dir/ext/health/" team/skills/local "$test_dir/ext/empty" 2>&1 >/dev/null)"
[[ "$err" == *'SKILL.md 없음'*empty* ]] || fail "경고 없음: $err"
test "$(cat "$dest/health/SKILL.md")" = health
test "$(cat "$dest/local/SKILL.md")" = local
test ! -e "$dest/empty"
grep -qxF /.claude/skills/health "$exclude"

# 다시 실행해도 그대로 두고 제외 목록에 중복 등록하지 않는다.
out="$(link_skills "$dest" "$test_dir/ext/health")"
[[ "$out" == *'이미 있음'* ]] || fail "이미 있음 출력 없음: $out"
test "$(grep -cxF /.claude/skills/health "$exclude")" = 1

# 사용자가 만든 같은 이름 항목은 덮어쓰지 않는다.
rm "$dest/health"; mkdir "$dest/health"; echo mine > "$dest/health/SKILL.md"
link_skills "$dest" "$test_dir/ext/health" 2>/dev/null
test "$(cat "$dest/health/SKILL.md")" = mine

# Codex 격리 홈(.team)에 만든 링크는 제외 목록에 올리지 않는다. 빈 목록이면 아무것도 하지 않는다.
link_skills "$PROJECT_DIR/.team/codex/.codex-home/skills" "$test_dir/ext/health" >/dev/null
test -f "$PROJECT_DIR/.team/codex/.codex-home/skills/health/SKILL.md"
! grep -q codex-home "$exclude" || fail '.team 링크가 제외 목록에 올라감'
[ -z "$(link_skills "$dest")" ] || fail '빈 목록인데 출력함'

echo "skill_links_test: ok"
