#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$repo_dir/tests/lib.sh"
load_functions install_claude_gstack link_gstack_skills link_skill git_exclude_add
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
GSTACK_DIR="$test_dir/home/.claude/skills/gstack"
PROJECT_DIR="$test_dir/proj"
YELLOW='' GREEN='' NC=''
CLAUDE_GSTACK_SKILLS=(health spec)
export TEST_GSTACK_LOG="$test_dir/setup.log"
bun() { :; }
mkdir -p "$PROJECT_DIR"; git -C "$PROJECT_DIR" init -q

git() {
    if [ "${1:-}" = clone ]; then
        [ "$*" = "clone --single-branch --depth 1 https://github.com/garrytan/gstack.git $GSTACK_DIR -q" ]
        mkdir -p "$GSTACK_DIR/health" "$GSTACK_DIR/spec"
        printf '# Health\n' > "$GSTACK_DIR/health/SKILL.md"
        cat > "$GSTACK_DIR/setup" <<'SETUP'
#!/usr/bin/env bash
set -eu
[ "$*" = '--host claude' ]
printf 'setup\n' >> "$TEST_GSTACK_LOG"
SETUP
        chmod +x "$GSTACK_DIR/setup"
    else
        command git "$@"
    fi
}

# 처음에는 공식 setup을 한 번 실행하고, 설치본이 있으면 다시 실행하지 않는다.
out="$(install_claude_gstack)"
[ "$out" = '  ✅  gstack 새로 설치됨' ] || { echo "새 설치 출력 불일치: $out"; exit 1; }
out="$(install_claude_gstack)"
[ "$out" = '  ℹ️  gstack 이미 설치됨' ] || { echo "기존 설치 출력 불일치: $out"; exit 1; }
test "$(cat "$TEST_GSTACK_LOG")" = setup

# 목록이 비면 설치하지 않는다.
rm -rf "$GSTACK_DIR" "$TEST_GSTACK_LOG"
( CLAUDE_GSTACK_SKILLS=(); [ -z "$(install_claude_gstack)" ] ) || { echo '목록이 비었는데 출력함'; exit 1; }
test ! -e "$GSTACK_DIR"
install_claude_gstack >/dev/null

# 스킬은 프로젝트 .claude/skills에 링크하고 git 로컬 제외 목록에 올린다. SKILL.md가 없는 항목(spec)은 건너뛴다.
link_gstack_skills "$GSTACK_DIR" "$PROJECT_DIR/.claude/skills" "${CLAUDE_GSTACK_SKILLS[@]}" 2>/dev/null
test -f "$PROJECT_DIR/.claude/skills/health/SKILL.md"
test ! -e "$PROJECT_DIR/.claude/skills/spec"
grep -qxF /.claude/skills/health "$PROJECT_DIR/.git/info/exclude"

# 이미 같은 링크면 "이미 있음"만 출력하고 제외 목록에 중복 등록하지 않는다.
out="$(link_gstack_skills "$GSTACK_DIR" "$PROJECT_DIR/.claude/skills" health)"
[[ "$out" == *'이미 있음'* ]] || { echo "이미 있음 출력 없음: $out"; exit 1; }
test "$(grep -cxF /.claude/skills/health "$PROJECT_DIR/.git/info/exclude")" = 1

# 사용자가 만든 같은 이름 항목은 덮어쓰지 않는다.
rm "$PROJECT_DIR/.claude/skills/health"; mkdir "$PROJECT_DIR/.claude/skills/health"; echo mine > "$PROJECT_DIR/.claude/skills/health/SKILL.md"
link_gstack_skills "$GSTACK_DIR" "$PROJECT_DIR/.claude/skills" health 2>/dev/null
test "$(cat "$PROJECT_DIR/.claude/skills/health/SKILL.md")" = mine

echo "claude_gstack_test: ok"
