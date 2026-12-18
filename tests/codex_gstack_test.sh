#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$repo_dir/tests/lib.sh"
load_functions codex_gstack_skills prepare_codex_gstack link_plugin_skills link_owned_skill team_owned_record
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
TEAM_SKILLS_ROOT="$test_dir/team dir"
TEAM_PATH="$PATH"
YELLOW='' NC=''
MEMBER_NAMES=(team-lead backend-developer code-reviewer)
MEMBER_AGENTS=(claude claude codex)
PANE_COUNT=3
declare -A CODEX_GSTACK_SKILL_SETS=([team-lead]='spec' [backend-developer]='health' [code-reviewer]='review')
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
[ "$out" = '  ✅  gstack 새로 설치됨 → code-reviewer' ] || { echo "새 설치 출력 불일치: $out"; exit 1; }
out="$(prepare_codex_gstack)"
[ "$out" = '  ℹ️  gstack 이미 설치됨 → code-reviewer' ] || { echo "기존 설치 출력 불일치: $out"; exit 1; }
root="$TEAM_SKILLS_ROOT/_assets/gstack"
test "$(cat "$TEST_GSTACK_LOG")" = "$root/codex-home|$root/state|review"
# 링크·환경 조건은 설치 결과(skills 디렉터리)로 판정한다. 별도 installed 마커는 만들어지지 않는다.
test -d "$root/codex-home/skills"
! grep -q 'gstack/installed' "$repo_dir/setup-team.sh"
role=code-reviewer
role_skills_dir="$TEAM_SKILLS_ROOT/$role/.agents/skills"
granted=()
link_plugin_skills gstack "$root/codex-home/skills" $(codex_gstack_skills "$role")
test -f "$role_skills_dir/gstack-review/SKILL.md"
test ! -e "$TEAM_SKILLS_ROOT/$role/.codex-home/hooks.json"
test ! -e "$TEAM_SKILLS_ROOT/team-lead/.agents/skills/gstack-spec"

MEMBER_AGENTS=(claude claude claude)
[ -z "$(prepare_codex_gstack)" ] || { echo 'Codex 역할이 없는데 출력함'; exit 1; }
test "$(wc -l < "$TEST_GSTACK_LOG")" -eq 1

# 선택 팩 스킬(diagram·health)이 빠진 기존 설치는 배정 스킬 전체를 --include로 다시 설치한다.
MEMBER_AGENTS=(codex codex codex)
CODEX_GSTACK_SKILL_SETS[team-lead]='diagram'
out="$(prepare_codex_gstack)"
[ "$out" = '  ✅  gstack 새로 설치됨 → team-lead backend-developer code-reviewer' ] || { echo "재설치 출력 불일치: $out"; exit 1; }
test "$(tail -n 1 "$TEST_GSTACK_LOG")" = "$root/codex-home|$root/state|diagram,health,review"
test -f "$root/codex-home/skills/gstack-diagram/SKILL.md"
prepare_codex_gstack >/dev/null
test "$(wc -l < "$TEST_GSTACK_LOG")" -eq 2
