#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$repo_dir/tests/lib.sh"
load_functions codex_gstack_skills prepare_codex_gstack link_gstack_skills link_skill git_exclude_add
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
TEAM_SKILLS_ROOT="$test_dir/team dir"
TEAM_PATH="$PATH"
YELLOW='' NC=''
PROJECT_DIR="$test_dir/proj"
CODEX_GSTACK_SKILLS=(review)
export TEST_GSTACK_LOG="$test_dir/setup.log"

git() {
    [ "$*" = "clone --single-branch --depth 1 https://github.com/garrytan/gstack.git $TEAM_SKILLS_ROOT/_assets/gstack/source" ]
    mkdir -p "${@: -1}"
    cat > "${@: -1}/setup" <<'SETUP'
#!/usr/bin/env bash
set -eu
[ "$1 $2 $3" = '--host codex --include' ]
printf '%s\n' "$CODEX_HOME|$GSTACK_STATE_ROOT|$4" >> "$TEST_GSTACK_LOG"
for s in ${4//,/ }; do
    mkdir -p "$CODEX_HOME/skills/gstack-$s"
    printf '# %s\n' "$s" > "$CODEX_HOME/skills/gstack-$s/SKILL.md"
done
printf '{}\n' > "$CODEX_HOME/hooks.json"
SETUP
    chmod +x "${@: -1}/setup"
}

out="$(prepare_codex_gstack)"
[ "$out" = '  ✅  gstack 새로 설치됨' ] || { echo "새 설치 출력 불일치: $out"; exit 1; }
out="$(prepare_codex_gstack)"
[ "$out" = '  ℹ️  gstack 이미 설치됨' ] || { echo "기존 설치 출력 불일치: $out"; exit 1; }
root="$TEAM_SKILLS_ROOT/_assets/gstack"
test "$(cat "$TEST_GSTACK_LOG")" = "$root/codex-home|$root/state|review"
# 링크, 환경 조건은 설치 결과(skills 디렉터리)로 판정한다. 별도 installed 마커는 만들어지지 않는다.
test -d "$root/codex-home/skills"
! grep -q 'gstack/installed' "$repo_dir/setup-team.sh"
# gstack 스킬은 격리된 CODEX_HOME의 skills에 링크한다(프로젝트 안이 아니라 제외 목록은 건드리지 않는다).
role_home="$TEAM_SKILLS_ROOT/codex/.codex-home"
mapfile -t names < <(codex_gstack_skills)
link_gstack_skills "$root/codex-home/skills" "$role_home/skills" "${names[@]}"
test -f "$role_home/skills/gstack-review/SKILL.md"
test ! -e "$role_home/hooks.json"

CODEX_GSTACK_SKILLS=()
[ -z "$(prepare_codex_gstack)" ] || { echo '목록이 비었는데 출력함'; exit 1; }
test "$(wc -l < "$TEST_GSTACK_LOG")" -eq 1

# 선택 팩 스킬(diagram, health)이 빠진 기존 설치는 배정 스킬 전체를 --include로 다시 설치한다.
CODEX_GSTACK_SKILLS=(review diagram health)
out="$(prepare_codex_gstack)"
[ "$out" = '  ✅  gstack 새로 설치됨' ] || { echo "재설치 출력 불일치: $out"; exit 1; }
test "$(tail -n 1 "$TEST_GSTACK_LOG")" = "$root/codex-home|$root/state|diagram,health,review"
test -f "$root/codex-home/skills/gstack-diagram/SKILL.md"
prepare_codex_gstack >/dev/null
test "$(wc -l < "$TEST_GSTACK_LOG")" -eq 2
