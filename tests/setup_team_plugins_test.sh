#!/bin/bash
# setup-team.sh의 플러그인 설치 판별·.team 재사용·기동 대기를 모의 CLI로 검증한다.
set -euo pipefail
BUSY_STATE_DIR="/state/o'wner/busy" REPORT_STATE_DIR="/state/o'wner/say" QUEUE_STATE_DIR="/state/o'wner/queue"   # setup-team.sh 전역을 흉내 낸다

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT_DIR="$repo_dir"   # setup-team.sh 전역을 흉내 낸다(role_prompt_content가 lib/team-core.md를 읽음)
script="$repo_dir/setup-team.sh"
bash -n "$script"

source "$repo_dir/tests/lib.sh"
load_functions plugin_skill_set provider_plugin_roles provider_plugin_needed claude_plugin_dir codex_plugin_cache \
    install_claude_plugins link_plugin_skills reset_generated_team_files \
    link_codex_base_assets prepare_codex_role_home codex_plugin_source \
    prepare_codex_skill_sources codex_role_matches write_codex_role_plugins \
    wait_claude_ready wait_for_pane start_codex_in_pane team_owned_record team_owned_adopt_identical team_owned_clean \
    link_owned_skill say_state_exports stop_hook_cmd_for_role write_codex_role_agents resolve_role_file shell_quote \
    child_guard_cmd start_claude_in_pane role_in role_prompt_content handoff_rows fence_strip merge_team_md _merge_team_md_src ensure_playwright_browser role_path

test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
YELLOW='' RED='' GREEN='' NC=''
sleep() { :; }
fail() { printf '실패: %s\n' "$*" >&2; exit 1; }
expect_in() { [[ "$2" == *"$1"* ]] || fail "'$1' 없음 in: $2"; }
expect_not_in() { [[ "$2" != *"$1"* ]] || fail "'$1' 있음 in: $2"; }

# ── Claude: 필요 여부·설치 판별 ─────────────────────────────────
export HOME="$test_dir/home"
plugins_dir="$HOME/.claude/plugins"
mkdir -p "$plugins_dir"
make_claude_install() { # <plugin@mp> <dir>
    mkdir -p "$2/.claude-plugin"
    : > "$2/.claude-plugin/plugin.json"
    python3 - "$plugins_dir/installed_plugins.json" "$1" "$2" <<'PY'
import json, os, sys
path, key, install = sys.argv[1:]
data = json.load(open(path)) if os.path.exists(path) else {"version": 2, "plugins": {}}
data["plugins"][key] = [{"scope": "user", "installPath": install}]
json.dump(data, open(path, "w"))
PY
}
# ponytail은 설치돼 있고, superpowers는 같은 이름의 다른 마켓플레이스 키로만 명세에 있다(빈 캐시 디렉터리 포함).
make_claude_install ponytail@ponytail "$plugins_dir/cache/ponytail/ponytail/1"
make_claude_install superpowers@anthropic-plugin-directory "$plugins_dir/cache/anthropic-plugin-directory/superpowers/1"
mkdir -p "$plugins_dir/cache/claude-plugins-official/superpowers"

declare -A CLAUDE_PLUGIN_MARKETPLACES=(
    [claude-plugins-official]=anthropics/claude-plugins-official
    [ponytail]=DietrichGebert/ponytail
    [caveman]=JuliusBrussee/caveman
)
declare -A CLAUDE_PLUGIN_ROLES=(
    ["superpowers@claude-plugins-official"]=""
    ["serena@claude-plugins-official"]="*"
    ["ponytail@ponytail"]="developer"
    ["caveman@caveman"]="team-lead"
)
declare -A CLAUDE_SUPERPOWERS_SKILL_SETS=([team-lead]="finishing-a-development-branch" [developer]="")

claude() { printf 'claude %s\n' "$*" >> "$test_dir/claude_calls"; }

# developer가 Codex면 Claude의 developer 전용 ponytail은 설치된 표시만 하고 명령은 없다.
PANE_COUNT=2 MEMBER_NAMES=(team-lead developer) MEMBER_AGENTS=(claude codex)
: > "$test_dir/claude_calls"
output="$(install_claude_plugins)"
expect_in "ℹ️  ponytail@ponytail 이미 설치됨 (Claude 역할에 필요 없음)" "$output"
# 배정이 * 여도 Claude로 기동하는 역할만 표시한다.
expect_in "✅  serena@claude-plugins-official 새로 설치됨 → team-lead" "$output"
expect_in "ℹ️  superpowers@claude-plugins-official 이미 설치됨 → (설치만)" "$output"
expect_in "✅  caveman@caveman 새로 설치됨" "$output"
# 설치 명세의 키가 마켓플레이스만 달라도(CLI 버전차) 같은 플러그인으로 인정한다.
expect_in "ℹ️  superpowers@claude-plugins-official 이미 설치됨" "$output"
[ "$(claude_plugin_dir superpowers@claude-plugins-official)" = "$plugins_dir/cache/anthropic-plugin-directory/superpowers/1" ] \
    || fail '동명 다른 마켓플레이스 키의 설치본을 못 찾음'
# 명세에 없는 캐시 디렉터리나 plugin.json 없는 설치 경로는 설치로 보지 않는다.
! claude_plugin_dir serena@claude-plugins-official >/dev/null || fail '명세 없는 캐시를 설치로 오인'
cp "$plugins_dir/installed_plugins.json" "$test_dir/manifest.bak"
make_claude_install broken@local "$plugins_dir/cache/local/broken/1"
rm "$plugins_dir/cache/local/broken/1/.claude-plugin/plugin.json"
! claude_plugin_dir broken@local >/dev/null || fail 'plugin.json 없는 설치 경로를 설치로 오인'
cp "$test_dir/manifest.bak" "$plugins_dir/installed_plugins.json"
calls="$(cat "$test_dir/claude_calls")"
expect_in "claude plugin install serena@claude-plugins-official" "$calls"
expect_not_in "install ponytail@ponytail" "$calls"
# 마켓플레이스 등록은 새로 설치할 플러그인의 것만 한다(ponytail 제외).
expect_in "marketplace add anthropics/claude-plugins-official" "$calls"
expect_in "marketplace add JuliusBrussee/caveman" "$calls"
expect_not_in "DietrichGebert/ponytail" "$calls"

# 필요 없고 설치도 안 된 것은 건너뛴다: team-lead만 Claude이고 developer 전용 플러그인이 미설치.
rm "$plugins_dir/installed_plugins.json"
make_claude_install superpowers@anthropic-plugin-directory "$plugins_dir/cache/x/superpowers/1"
: > "$test_dir/claude_calls"
output="$(install_claude_plugins)"
expect_in "⏭️  ponytail@ponytail 건너뜀" "$output"
expect_not_in "install ponytail@ponytail" "$(cat "$test_dir/claude_calls")"
expect_not_in "DietrichGebert/ponytail" "$(cat "$test_dir/claude_calls")"

# developer가 Claude면 developer 전용 ponytail을 새로 설치한다.
MEMBER_AGENTS=(claude claude)
: > "$test_dir/claude_calls"
output="$(install_claude_plugins)"
expect_in "✅  ponytail@ponytail 새로 설치됨 → developer" "$output"

# 선택 스킬 원본만 필요한 플러그인(활성화 역할 없음)도 설치 대상이다.
provider_plugin_needed claude superpowers@claude-plugins-official || fail 'superpowers 원본 필요'
CLAUDE_SUPERPOWERS_SKILL_SETS=([team-lead]="" [developer]="")
! provider_plugin_needed claude superpowers@claude-plugins-official || fail 'superpowers 불필요'

# 설치 실패는 성공으로 표시하지 않는다.
claude() { return 1; }
output="$(install_claude_plugins)"
expect_in "설치 실패" "$output"
expect_not_in "✅  serena" "$output"

# ── .team 재사용: 도구 소유 생성물만 지우고 사용자 항목은 보존 ───────
TEAM_SKILLS_ROOT="$test_dir/team" RUNTIME_DIR="$test_dir/team/_runtime"
BIN_DIR="$test_dir/bin" PROJECT_DIR="$test_dir/project" TEAM_DIR="$test_dir/teamdir" SESSION=s
mkdir -p "$TEAM_SKILLS_ROOT"/{dev/.codex-home/plugins/cache,dev/.agents/skills,dev/.codex,rev/.claude/skills,_runtime,_assets} "$PROJECT_DIR/team" "$test_dir/src/tool-skill" "$test_dir/src/other"
: > "$TEAM_SKILLS_ROOT/dev/.codex-home/plugins/cache/keep"
: > "$TEAM_SKILLS_ROOT/_runtime/old.prompt.md"
: > "$TEAM_SKILLS_ROOT/_assets/keep"
printf '# Generated by ai-setup. Edit team/{role}.md instead.\nold\n' > "$TEAM_SKILLS_ROOT/dev/AGENTS.md"
printf 'user\n' > "$TEAM_SKILLS_ROOT/rev/AGENTS.md"
: > "$TEAM_SKILLS_ROOT/dev/.agents/skills/user-file"

# 소유 기록이 없는 기존 .team/: 사용자 링크·hooks.json·AGENTS.md는 모두 보존한다.
ln -s "$test_dir/src/other" "$TEAM_SKILLS_ROOT/dev/.agents/skills/my-skill"
ln -s "$test_dir/src/other" "$TEAM_SKILLS_ROOT/rev/.claude/skills/my-claude-skill"
printf '{"hooks":"mine"}' > "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json"
reset_generated_team_files
[ ! -e "$TEAM_SKILLS_ROOT/_runtime" ] || fail '_runtime 남음'
[ -f "$TEAM_SKILLS_ROOT/dev/AGENTS.md" ] || fail '기록 없는 표지 AGENTS.md가 표지만 보고 삭제됨'
[ -L "$TEAM_SKILLS_ROOT/dev/.agents/skills/my-skill" ] || fail '사용자 .agents 링크 삭제됨'
[ -L "$TEAM_SKILLS_ROOT/rev/.claude/skills/my-claude-skill" ] || fail '사용자 .claude 링크 삭제됨'
[ "$(cat "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json")" = '{"hooks":"mine"}' ] || fail '사용자 hooks.json 변경됨'
[ -e "$TEAM_SKILLS_ROOT/dev/.agents/skills/user-file" ] || fail '사용자 파일 삭제됨'
[ -e "$TEAM_SKILLS_ROOT/dev/.codex-home/plugins/cache/keep" ] || fail 'Codex 홈 캐시 삭제됨'
[ -e "$TEAM_SKILLS_ROOT/_assets/keep" ] || fail '자산 홈 삭제됨'
[ "$(cat "$TEAM_SKILLS_ROOT/rev/AGENTS.md")" = user ] || fail '사용자 AGENTS.md 변경됨'

# 소유 기록이 없는 hooks.json은 log-hook 경로가 들어 있어도 내용으로 추정해 지우지 않는다.
printf '{"x":"%s/log-hook dev"}' "$BIN_DIR" > "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json"
reset_generated_team_files
[ "$(cat "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json")" = "{\"x\":\"$BIN_DIR/log-hook dev\"}" ] || fail '기록 없는 옛 hooks.json 삭제됨'
rm "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json"

# 재실행 경로: 사용자 항목과 같은 경로는 덮어쓰지 않고, 빈 경로는 만들어 소유 기록에 남긴다.
role=dev role_skills_dir="$TEAM_SKILLS_ROOT/dev/.agents/skills" granted=()
mkdir -p "$test_dir/plug/mine" "$test_dir/plug/tool-skill" "$test_dir/plug/other-skill"
: > "$test_dir/plug/mine/SKILL.md"; : > "$test_dir/plug/tool-skill/SKILL.md"; : > "$test_dir/plug/other-skill/SKILL.md"
ln -s "$test_dir/src/other" "$role_skills_dir/mine"            # 사용자 링크와 경로 충돌
mkdir -p "$role_skills_dir/other-skill"                        # 사용자 디렉터리와 경로 충돌
output="$(link_plugin_skills plug "$test_dir/plug" mine tool-skill other-skill 2>&1)"
expect_in "'.agents/skills/mine'에 기존 항목이 있어 덮어쓰지 않습니다" "$output"
expect_in "'.agents/skills/other-skill'에 기존 항목이 있어 덮어쓰지 않습니다" "$output"
link_plugin_skills plug "$test_dir/plug" mine tool-skill other-skill 2>/dev/null
[ "$(readlink "$role_skills_dir/mine")" = "$test_dir/src/other" ] || fail '충돌한 사용자 링크가 바뀜'
[ -d "$role_skills_dir/other-skill" ] && [ ! -L "$role_skills_dir/other-skill" ] || fail '충돌한 사용자 디렉터리가 바뀜'
[ "$(readlink "$role_skills_dir/tool-skill")" = "$test_dir/plug/tool-skill" ] || fail '도구 스킬 링크 미생성'
grep -qP '^L\t\.agents/skills/tool-skill\t' "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned" || fail '소유 기록 누락'
! grep -q 'mine\|other-skill' "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned" || fail '사용자 항목이 소유 기록에 들어감'

role=dev role_skills_dir="$TEAM_SKILLS_ROOT/dev/.agents/skills"

# Codex hooks.json: 새로 만들면 소유 기록에 남고, 구성에서 빠지면 다음 실행에서 지워진다.
mkdir -p "$TEAM_DIR/roles"
printf '# role\n' > "$TEAM_DIR/roles/dev.md"
MEMBER_NAMES=(team-lead dev)
write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>/dev/null
[ -f "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json" ] || fail 'hooks.json 미생성'
grep -qP '^F\t\.codex/hooks.json\t' "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned" || fail 'hooks.json 소유 기록 누락'
reset_generated_team_files
[ ! -e "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json" ] || fail '구성에서 빠진 도구 hooks.json 남음'
[ ! -L "$role_skills_dir/tool-skill" ] || fail '구성에서 빠진 도구 스킬 링크 남음'
[ -L "$role_skills_dir/mine" ] && [ -d "$role_skills_dir/other-skill" ] || fail '정리 중 사용자 항목 삭제됨'
[ ! -e "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned" ] || fail '소유 기록이 비워지지 않음'

# 기록된 도구 hooks.json을 사용자가 고치면(log-hook 명령은 그대로 둬도) 보존한다.
write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>/dev/null
grep -qF "$BIN_DIR/log-hook" "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json" || fail '생성 hooks.json에 log-hook 없음'
printf '\n' >> "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json"
edited_sum="$(sha256sum < "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json")"
reset_generated_team_files
[ -f "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json" ] && [ "$(sha256sum < "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json")" = "$edited_sum" ] || fail '고친 도구 hooks.json 삭제됨(log-hook 포함)'
rm "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json"

# 사용자가 만든 hooks.json은 생성 단계에서도 덮어쓰지 않고, 도구 파일을 사용자가 고치면 보존한다.
printf '{"hooks":"mine"}' > "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json"
output="$(write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>&1)"
expect_in "기존 .codex/hooks.json이 있어" "$output"
expect_not_in "훅이 빠짐" "$output"
[ "$(cat "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json")" = '{"hooks":"mine"}' ] || fail '생성 단계가 사용자 hooks.json 덮어씀'
! grep -q 'hooks.json' "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned" 2>/dev/null || fail '사용자 hooks.json이 소유 기록에 들어감'
rm "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json"
write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>/dev/null
printf '{"hooks":"edited"}' > "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json"
reset_generated_team_files
[ "$(cat "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json")" = '{"hooks":"edited"}' ] || fail '사용자가 고친 hooks.json 삭제됨'
# 연속 재실행에서도 안정적이다.
reset_generated_team_files; reset_generated_team_files
[ "$(cat "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json")" = '{"hooks":"edited"}' ] || fail '연속 재실행 후 hooks.json 변경'
# AGENTS.md: 새로 쓰면 소유 기록에 남고, 만든 그대로면 정리, 고쳤거나 기록 없으면 보존한다.
rm -f "$TEAM_SKILLS_ROOT/dev/AGENTS.md" "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json"
write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>/dev/null
grep -qP '^F\tAGENTS.md\t' "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned" || fail 'AGENTS.md 소유 기록 누락'
reset_generated_team_files
[ ! -e "$TEAM_SKILLS_ROOT/dev/AGENTS.md" ] || fail '만든 그대로인 AGENTS.md 남음'
write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>/dev/null
printf 'my own instructions\n' >> "$TEAM_SKILLS_ROOT/dev/AGENTS.md"
mine_sum="$(sha256sum < "$TEAM_SKILLS_ROOT/dev/AGENTS.md")"
reset_generated_team_files
[ -f "$TEAM_SKILLS_ROOT/dev/AGENTS.md" ] && [ "$(sha256sum < "$TEAM_SKILLS_ROOT/dev/AGENTS.md")" = "$mine_sum" ] || fail '사용자가 덧붙인 AGENTS.md(표지 유지) 삭제됨'
# 역할 지침 조회 순서: 프로젝트 team/roles → 프로젝트 team(예전 위치) → 저장소 team/roles.
printf 'repo\n' > "$TEAM_DIR/roles/dev.md"
[ "$(resolve_role_file dev)" = "$TEAM_DIR/roles/dev.md" ] || fail '저장소 기본 지침 조회 실패'
printf 'legacy\n' > "$PROJECT_DIR/team/dev.md"
[ "$(resolve_role_file dev)" = "$PROJECT_DIR/team/dev.md" ] || fail '프로젝트 예전 위치 폴백 실패'
mkdir -p "$PROJECT_DIR/team/roles"; printf 'new\n' > "$PROJECT_DIR/team/roles/dev.md"
[ "$(resolve_role_file dev)" = "$PROJECT_DIR/team/roles/dev.md" ] || fail '프로젝트 team/roles 우선 실패'
rm -rf "$PROJECT_DIR/team/roles" "$PROJECT_DIR/team/dev.md"
# 예전 헤더로 만든 같은 내용의 기록 없는 AGENTS.md는 생성물로 인식해 새 헤더로 갱신하고 소유 기록에 올린다.
rm -f "$TEAM_SKILLS_ROOT/dev/AGENTS.md" "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned"
write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>/dev/null
sed -i '1s#.*#\# Generated by ai-setup. Edit team/{role}.md instead.#' "$TEAM_SKILLS_ROOT/dev/AGENTS.md"
rm -f "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned"
write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>/dev/null
head -1 "$TEAM_SKILLS_ROOT/dev/AGENTS.md" | grep -qF 'Edit team/roles/{role}.md' || fail '예전 헤더 AGENTS.md가 새 헤더로 갱신되지 않음'
grep -qP '^F\tAGENTS.md\t' "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned" || fail '예전 헤더 AGENTS.md 소유 기록 누락'
# 예전 헤더 AGENTS.md가 다른 파일과 하드 링크여도 그 파일은 원래 바이트를 유지하고, 소유 기록은 한 번만 남는다.
rm -f "$TEAM_SKILLS_ROOT/dev/AGENTS.md" "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned" "$test_dir/hl-other"
write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>/dev/null
sed -i '1s#.*#\# Generated by ai-setup. Edit team/{role}.md instead.#' "$TEAM_SKILLS_ROOT/dev/AGENTS.md"
rm -f "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned"; ln "$TEAM_SKILLS_ROOT/dev/AGENTS.md" "$test_dir/hl-other"
hl_sum="$(sha256sum < "$test_dir/hl-other")"
chmod 600 "$TEAM_SKILLS_ROOT/dev/AGENTS.md"; legacy_mode=600
printf 'user notes\n' > "$TEAM_SKILLS_ROOT/dev/.AGENTS.md.new"
write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>/dev/null
[ "$(sha256sum < "$test_dir/hl-other")" = "$hl_sum" ] || fail '하드 링크된 다른 파일이 바뀜'
head -1 "$TEAM_SKILLS_ROOT/dev/AGENTS.md" | grep -qF 'Edit team/roles/{role}.md' || fail '하드 링크 예전 헤더가 갱신되지 않음'
[ "$(grep -cP '^F\tAGENTS.md\t' "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned")" = 1 ] || fail 'AGENTS.md 소유 기록이 중복됨'
[ "$(stat -c %a "$TEAM_SKILLS_ROOT/dev/AGENTS.md")" = "$legacy_mode" ] || fail '예전 헤더 갱신이 파일 권한을 바꿈'
[ "$(cat "$TEAM_SKILLS_ROOT/dev/.AGENTS.md.new")" = 'user notes' ] || fail '기존 .AGENTS.md.new가 바뀌거나 사라짐'
rm -f "$test_dir/hl-other" "$TEAM_SKILLS_ROOT/dev/.AGENTS.md.new"
# 예전 헤더라도 내용이 다르면(사용자 수정) 보존한다.
printf '# Generated by ai-setup. Edit team/{role}.md instead.\nmine\n' > "$TEAM_SKILLS_ROOT/dev/AGENTS.md"; rm -f "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned"
write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>/dev/null
[ "$(sed -n 2p "$TEAM_SKILLS_ROOT/dev/AGENTS.md")" = mine ] || fail '내용이 다른 예전 헤더 AGENTS.md를 덮어씀'
mine_sum="$(sha256sum < "$TEAM_SKILLS_ROOT/dev/AGENTS.md")"
# 생성 단계도 남아 있는 AGENTS.md(표지 있음·없음·링크)를 덮어쓰지 않는다.
output="$(write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>&1)"
expect_in "기존 AGENTS.md가 있어" "$output"
[ "$(sha256sum < "$TEAM_SKILLS_ROOT/dev/AGENTS.md")" = "$mine_sum" ] || fail '생성 단계가 고친 AGENTS.md 덮어씀'
rm "$TEAM_SKILLS_ROOT/dev/AGENTS.md"
printf 'mine\n' > "$TEAM_SKILLS_ROOT/dev/AGENTS.md"
write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>/dev/null
[ "$(cat "$TEAM_SKILLS_ROOT/dev/AGENTS.md")" = 'mine' ] || fail '사용자 AGENTS.md 덮어씀'
rm "$TEAM_SKILLS_ROOT/dev/AGENTS.md"
printf 'linked\n' > "$test_dir/src/agents-target.md"
ln -s "$test_dir/src/agents-target.md" "$TEAM_SKILLS_ROOT/dev/AGENTS.md"
write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>/dev/null
reset_generated_team_files
[ -L "$TEAM_SKILLS_ROOT/dev/AGENTS.md" ] && [ "$(cat "$test_dir/src/agents-target.md")" = linked ] || fail '사용자 AGENTS.md 링크 변경/삭제됨'
rm "$TEAM_SKILLS_ROOT/dev/AGENTS.md"

# 소유 기록만 사라진 동일 생성본은 경고 없이 재등록하고, 다음 실행에서 갱신한다.
write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>/dev/null
rm "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned"
output="$(write_codex_role_agents dev "$TEAM_SKILLS_ROOT/dev" 0.1 key 2>&1)"
[ -z "$output" ] || fail "동일 생성본 재등록에 경고: $output"
grep -qP '^F\tAGENTS.md\t' "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned" || fail '동일 AGENTS.md 소유 기록 복구 누락'
grep -qP '^F\t\.codex/hooks.json\t' "$TEAM_SKILLS_ROOT/dev/.ai-setup-owned" || fail '동일 hooks.json 소유 기록 복구 누락'
reset_generated_team_files
[ ! -e "$TEAM_SKILLS_ROOT/dev/AGENTS.md" ] && [ ! -e "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json" ] || fail '재등록한 생성본이 다음 실행에 정리되지 않음'

# ── Codex: 역할 홈 재사용·기본 홈 설치본 연결·신규 설치 ───────────
base_codex_home="$test_dir/base"
codex_assets_home="$TEAM_SKILLS_ROOT/_assets/codex-home"
make_codex_cache() { # <home> <plugin@mp>
    local dir="$1/plugins/cache/${2##*@}/${2%@*}/1.0"
    mkdir -p "$dir/.codex-plugin" "$dir/skills/probe"
    : > "$dir/.codex-plugin/plugin.json"
    : > "$dir/skills/probe/SKILL.md"
}
codex() {
    printf '%s %s\n' "${CODEX_HOME:-}" "$*" >> "$test_dir/codex_calls"
    if [ "$1 $2" = 'plugin add' ]; then
        # 성공한 설치는 해당 홈에 설치 명세를 남긴다.
        [ "${install_exit:-0}" != 0 ] || make_codex_cache "$CODEX_HOME" "$3"
        return "${install_exit:-0}"
    fi
}
declare -A CODEX_PLUGIN_ROLES=(
    ["have-base@local"]="developer" ["have-role@local"]="developer" ["fresh@local"]="developer"
    ["unused-installed@local"]="code-reviewer" ["unused-missing@local"]="code-reviewer"
    ["superpowers@openai-curated-remote"]=""
)
declare -A CODEX_SUPERPOWERS_SKILL_SETS=([developer]="probe")
PANE_COUNT=2 MEMBER_NAMES=(team-lead developer) MEMBER_AGENTS=(claude codex)
make_codex_cache "$base_codex_home" have-base@local
make_codex_cache "$base_codex_home" unused-installed@local
role_home="$TEAM_SKILLS_ROOT/developer/.codex-home"
make_codex_cache "$role_home" have-role@local
: > "$test_dir/codex_calls"
output="$(prepare_codex_role_home developer "$role_home")"
expect_in "ℹ️  have-role@local 이미 설치됨 → developer" "$output"
expect_in "ℹ️  have-base@local 로컬에 이미 설치됨(다른 홈 설치본 재사용) → developer" "$output"
expect_in "✅  fresh@local 새로 설치됨 → developer" "$output"
calls="$(cat "$test_dir/codex_calls")"
expect_in "$role_home plugin add fresh@local" "$calls"
expect_not_in "plugin add have-base@local" "$calls"
expect_not_in "plugin add have-role@local" "$calls"
# 기본 홈 설치본이 역할 홈에서 실제로 쓰이고, 활성화는 역할별 config가 정한다.
codex_plugin_cache "$role_home" have-base@local >/dev/null || fail '역할 홈에 연결 안 됨'
grep -qF '[plugins."have-base@local"]' "$role_home/config.toml" || fail '역할 홈 활성화 누락'
# 재실행해도 설치 명령이 늘지 않는다(fresh 설치본 흉내 후).
make_codex_cache "$role_home" fresh@local
: > "$test_dir/codex_calls"
output="$(prepare_codex_role_home developer "$role_home")"
expect_not_in "plugin add" "$(cat "$test_dir/codex_calls")"
expect_in "ℹ️  fresh@local 이미 설치됨" "$output"

# 필요 없는 플러그인: 설치돼 있으면 표시만, 없으면 건너뛴다. 스킬 원본은 snapshot을 쓴다.
: > "$test_dir/codex_calls"
mkdir -p "$base_codex_home/.tmp/plugins/plugins/superpowers/skills/probe"
: > "$base_codex_home/.tmp/plugins/plugins/superpowers/skills/probe/SKILL.md"
output="$(prepare_codex_skill_sources)"
expect_in "ℹ️  unused-installed@local 이미 설치됨" "$output"
expect_in "⏭️  unused-missing@local 건너뜀" "$output"
expect_in "superpowers@openai-curated-remote 스킬 원본 이미 있음" "$output"
[ ! -s "$test_dir/codex_calls" ] || fail "불필요한 설치 호출: $(cat "$test_dir/codex_calls")"

# 원본이 어디에도 없으면 전역 설정을 건드리지 않고 팀 자산 홈에 설치한다.
rm -rf "$base_codex_home/.tmp"
output="$(prepare_codex_skill_sources)"
expect_in "✅  superpowers@openai-curated-remote 스킬 원본으로 새로 설치됨" "$output"
expect_in "$codex_assets_home plugin add superpowers@openai-curated-remote" "$(cat "$test_dir/codex_calls")"

# 역할 홈에만 설치된 플러그인도 선택 스킬 원본으로 재사용한다(설치 명령 0회).
reuse_case() { # <이름> : base/assets/role 중 설치본을 어디에 둘지는 호출 전에 준비한다
    : > "$test_dir/codex_calls"
    prepare_codex_skill_sources > "$test_dir/reuse_out" 2>&1
}
MEMBER_AGENTS=(claude codex); MEMBER_NAMES=(team-lead developer)
declare -A CODEX_PLUGIN_ROLES=(["superpowers@local"]="")
declare -A CODEX_SUPERPOWERS_SKILL_SETS=([developer]="probe")
rm -rf "$base_codex_home" "$TEAM_SKILLS_ROOT/developer/.codex-home" "$codex_assets_home"
make_codex_cache "$TEAM_SKILLS_ROOT/developer/.codex-home" superpowers@local
reuse_case
[ ! -s "$test_dir/codex_calls" ] || fail "역할 홈 설치본이 있는데 설치함: $(cat "$test_dir/codex_calls")"
grep -qF '스킬 원본 이미 있음' "$test_dir/reuse_out" || fail '역할 홈 설치본을 원본으로 못 찾음'
rm -rf "$TEAM_SKILLS_ROOT/developer/.codex-home"
make_codex_cache "$codex_assets_home" superpowers@local
reuse_case
[ ! -s "$test_dir/codex_calls" ] || fail "자산 홈 설치본이 있는데 설치함"
rm -rf "$codex_assets_home"
reuse_case
[ "$(grep -c 'plugin add superpowers@local' "$test_dir/codex_calls")" = 1 ] || fail '설치본이 없으면 정확히 1회 설치해야 함'
grep -qF "$codex_assets_home plugin add" "$test_dir/codex_calls" || fail '자산 홈에 설치되지 않음'
# 활성화와 스킬 원본을 겸하는 플러그인은 첫 실행에서 자산 홈에 중복 설치하지 않는다.
rm -rf "$codex_assets_home" "$TEAM_SKILLS_ROOT/developer/.codex-home"
declare -A CODEX_PLUGIN_ROLES=(["superpowers@local"]="developer")
reuse_case
[ ! -s "$test_dir/codex_calls" ] || fail "활성화+스킬 원본 플러그인을 자산 홈에 중복 설치함"
: > "$test_dir/codex_calls"
prepare_codex_role_home developer "$TEAM_SKILLS_ROOT/developer/.codex-home" >/dev/null
[ "$(grep -c 'plugin add superpowers@local' "$test_dir/codex_calls")" = 1 ] || fail '역할 홈 설치가 정확히 1회가 아님'
codex_plugin_source superpowers@local skills >/dev/null || fail '역할 홈 설치본이 스킬 원본으로 안 잡힘'
# 자산 홈에 먼저 설치된 것은 역할 홈 준비에서 다시 받지 않고 연결한다.
rm -rf "$TEAM_SKILLS_ROOT/developer/.codex-home"
make_codex_cache "$codex_assets_home" superpowers@local
: > "$test_dir/codex_calls"
prepare_codex_role_home developer "$TEAM_SKILLS_ROOT/developer/.codex-home" >/dev/null
! grep -q 'plugin add' "$test_dir/codex_calls" || fail '자산 홈 설치본을 두고 재설치함'
codex_plugin_cache "$TEAM_SKILLS_ROOT/developer/.codex-home" superpowers@local >/dev/null || fail '자산 홈 설치본이 역할 홈에 연결 안 됨'

# 다른 역할 홈에만 설치된 플러그인: 활성화 역할의 홈 준비도 재설치 없이 연결하고 config는 역할별로 유지한다.
rm -rf "$base_codex_home" "$codex_assets_home" "$TEAM_SKILLS_ROOT/developer/.codex-home" "$TEAM_SKILLS_ROOT/other/.codex-home"
make_codex_cache "$TEAM_SKILLS_ROOT/other/.codex-home" superpowers@local
: > "$test_dir/codex_calls"
reuse_case
[ ! -s "$test_dir/codex_calls" ] || fail '다른 역할 홈 설치본이 있는데 자산 홈에 설치함'
output="$(prepare_codex_role_home developer "$TEAM_SKILLS_ROOT/developer/.codex-home")"
! grep -q 'plugin add' "$test_dir/codex_calls" || fail "다른 역할 홈 설치본이 있는데 plugin add 호출: $(cat "$test_dir/codex_calls")"
expect_in "superpowers@local 로컬에 이미 설치됨(다른 홈 설치본 재사용) → developer" "$output"
codex_plugin_cache "$TEAM_SKILLS_ROOT/developer/.codex-home" superpowers@local >/dev/null || fail '다른 역할 홈 설치본이 연결 안 됨'
grep -qF '[plugins."superpowers@local"]' "$TEAM_SKILLS_ROOT/developer/.codex-home/config.toml" || fail '역할별 활성화 누락'
! grep -qF 'superpowers' "$TEAM_SKILLS_ROOT/other/.codex-home/config.toml" 2>/dev/null || fail '다른 역할 config가 바뀜'
rm -rf "$TEAM_SKILLS_ROOT/other" "$TEAM_SKILLS_ROOT/developer/.codex-home"

# ── 빈 플러그인 배열: 오류·명령 없이 건너뛰고 set -e에서도 이어진다 ──
CLAUDE_PLUGIN_ROLES=() CODEX_PLUGIN_ROLES=()
: > "$test_dir/claude_calls"; : > "$test_dir/codex_calls"
claude() { printf 'claude %s\n' "$*" >> "$test_dir/claude_calls"; }
set +e
( set -e; install_claude_plugins; echo after-claude ) > "$test_dir/empty_out" 2>&1; rc_claude=$?
( set -e; prepare_codex_skill_sources; echo after-codex ) >> "$test_dir/empty_out" 2>&1; rc_codex=$?
set -e
[ "$rc_claude" = 0 ] && [ "$rc_codex" = 0 ] || fail "빈 배열에서 비정상 종료: $rc_claude $rc_codex: $(cat "$test_dir/empty_out")"
grep -q 'after-claude' "$test_dir/empty_out" && grep -q 'after-codex' "$test_dir/empty_out" || fail '빈 배열 뒤 단계가 진행되지 않음'
! grep -q 'bad array subscript' "$test_dir/empty_out" || fail 'bad array subscript'
[ ! -s "$test_dir/claude_calls" ] && [ ! -s "$test_dir/codex_calls" ] || fail '빈 배열인데 명령 호출'

declare -A CODEX_PLUGIN_ROLES=(
    ["have-base@local"]="developer" ["have-role@local"]="developer" ["fresh@local"]="developer"
    ["unused-installed@local"]="code-reviewer" ["unused-missing@local"]="code-reviewer"
    ["superpowers@openai-curated-remote"]=""
)
rm -rf "$codex_assets_home"
mkdir -p "$base_codex_home"

# 필요한 역할이 Claude뿐이면 Codex 설치는 하지 않는다.
MEMBER_AGENTS=(claude claude)
: > "$test_dir/codex_calls"
output="$(prepare_codex_skill_sources)"
expect_in "⏭️  superpowers@openai-curated-remote 건너뜀" "$output"
[ ! -s "$test_dir/codex_calls" ] || fail 'Claude 전용 팀에서 Codex 설치 호출'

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

# ── 경로 직렬화: 공백·따옴표·달러·백틱이 든 경로가 명령으로 평가되지 않고 argv로 전달된다 ──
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
mkdir -p "$BIN_DIR" "$TEAM_SKILLS_ROOT/dev/.claude/skills" "$TEAM_SKILLS_ROOT/dev/.codex-home" "$TEAM_DIR/roles"
printf '# role\n' > "$TEAM_DIR/roles/dev.md"
for n in say log-hook; do ln -sf "$fakebin/fake" "$BIN_DIR/$n"; done
MEMBER_NAMES=(team-lead dev)
CLAUDE_PLUGIN_ROLES=() CLAUDE_PLUGIN_MARKETPLACES=()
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
log_has "PWD=$TEAM_SKILLS_ROOT/dev" || fail 'Claude cwd 불일치'
log_has "ARG=$RUNTIME_DIR/dev.settings.json" || fail '--settings 경로가 argv로 전달되지 않음'
log_has "ARG=$RUNTIME_DIR/dev.prompt.md" || fail '지침 파일 경로가 argv로 전달되지 않음'
log_has "ARG=claude-x" && log_has "ARG=high" && log_has "ARG=--dangerously-skip-permissions" && log_has "ARG=project" || fail 'Claude 옵션 전달 불일치'
[ ! -e "$test_dir/pwned" ] || fail '경로의 백틱이 명령으로 평가됨'
# 훅 JSON은 유효하고, 안의 셸 명령도 같은 경로를 인자로 전달한다.
python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$RUNTIME_DIR/dev.settings.json" || fail 'settings JSON 오류'
python3 -I -c 'import json,sys; assert json.load(open(sys.argv[1]))["skipDangerousModePermissionPrompt"] is True' "$RUNTIME_DIR/dev.settings.json" || fail '우회 모드 경고 생략 누락(낮은 pane에서 기동 멈춤)'
: > "$FAKE_LOG"
run_hook_commands "$RUNTIME_DIR/dev.settings.json"
log_has "CALL=log-hook" && log_has "ARG=dev" && log_has "ARG=$PROJECT_DIR" || fail 'Claude log-hook 인자 불일치'
log_has "CALL=say" && log_has "ARG=s:team-lead" || fail 'Stop 훅의 say 호출 불일치'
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
    # API 오류·한도로 끝난 턴도 Stop과 같은 정리·drain을 거친다.
    stop = [h["command"] for g in d["Stop"] for h in g["hooks"]][-1]
    assert stop in [h["command"] for g in d.get("StopFailure", []) for h in g["hooks"]], "StopFailure에 Stop 명령 없음"
else:
    c = cmds("Interrupt")
    assert "rm -f '/state/o'\\''wner/busy/" in c and "--drain-one" in c, c
    assert "s:team-lead" not in c, "Interrupt가 미보고 신호를 보냄"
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

# Playwright 배정 역할의 settings에만 플러그인과 헤드리스 환경변수가 들어간다.
(
    CLAUDE_PLUGIN_ROLES=([playwright@claude-plugins-official]="frontend-developer uiux-designer")
    CLAUDE_PLUGIN_MARKETPLACES=([claude-plugins-official]="anthropics/claude-plugins-official")
    start_claude_in_pane s:0.2 claude-x frontend-developer high || fail 'frontend-developer Claude 기동 실패'
    start_claude_in_pane s:0.3 claude-x backend-developer high || fail 'backend-developer Claude 기동 실패'
    python3 -I - "$RUNTIME_DIR" <<'PY' || fail 'Playwright settings 주입 오류'
import json, sys
def settings(role):
    return json.load(open(f"{sys.argv[1]}/{role}.settings.json"))
key = "playwright@claude-plugins-official"
assigned, other = settings("frontend-developer"), settings("backend-developer")
assert assigned["env"]["PLAYWRIGHT_MCP_HEADLESS"] == "true"
assert assigned["env"]["PLAYWRIGHT_MCP_BROWSER"] == "chromium"
assert assigned["enabledPlugins"][key] is True
assert not {"PLAYWRIGHT_MCP_HEADLESS", "PLAYWRIGHT_MCP_BROWSER"} & set(other["env"])
assert key not in other.get("enabledPlugins", {})
PY
)

# 브라우저 준비는 배정된 공급자 역할에서만 돌고, 설치가 실패해도 기동을 막지 않는다.
(
    npx() { printf '%s\n' "$*" >> "$test_dir/npx_calls"; return "${NPX_RC:-0}"; }
    run_browser_step() {
        # 사용법: run_browser_step <공급자> <기대 npx 호출 수>
        : > "$test_dir/npx_calls"
        ensure_playwright_browser "$1" > "$test_dir/browser_out"
        [ "$(wc -l < "$test_dir/npx_calls")" -eq "$2" ] || fail "브라우저 설치 호출 수 불일치 ($1, 기대 $2)"
    }
    PLAYWRIGHT_BROWSER_READY=""
    CLAUDE_PLUGIN_ROLES=() CODEX_PLAYWRIGHT_ROLES=""
    MEMBER_NAMES=(team-lead frontend-developer) MEMBER_AGENTS=(claude claude)
    run_browser_step claude 0
    CLAUDE_PLUGIN_ROLES=([playwright@claude-plugins-official]="frontend-developer")
    run_browser_step claude 1
    expect_in 'install-browser chrome-for-testing' "$(cat "$test_dir/npx_calls")"
    expect_in 'Playwright 브라우저 준비됨' "$(cat "$test_dir/browser_out")"
    # 같은 실행에서 다른 공급자 단계는 받은 브라우저를 재사용한다.
    CODEX_PLAYWRIGHT_ROLES="frontend-developer" MEMBER_AGENTS=(claude codex)
    PLAYWRIGHT_BROWSER_READY=1
    run_browser_step codex 0
    expect_in 'Playwright 브라우저 이미 준비됨' "$(cat "$test_dir/browser_out")"
    PLAYWRIGHT_BROWSER_READY=""
    # Claude 배분만 있는 역할이 Codex로 돌면 Claude 단계에서는 받지 않는다.
    CODEX_PLAYWRIGHT_ROLES=""
    run_browser_step claude 0
    run_browser_step codex 0
    CODEX_PLAYWRIGHT_ROLES="frontend-developer"
    run_browser_step claude 0
    run_browser_step codex 1
    NPX_RC=1 PLAYWRIGHT_BROWSER_READY=""
    run_browser_step codex 1
    expect_in 'Playwright 브라우저 설치 실패' "$(cat "$test_dir/browser_out")"
)

# Codex: 실제 write_codex_role_agents와 hooks.json을 포함해 같은 검증
printf 'Ask Codex to do anything\n' > "$screen_file"
: > "$FAKE_LOG"
start_codex_in_pane s:0.1 gpt-x dev high || fail '특수문자 경로에서 Codex 기동 실패'
bash -n <<< "$(cat "$test_dir/sent_cmd")" || fail 'Codex 기동 명령 문법 오류'
grep -qF "$fakebin/codex" "$test_dir/sent_cmd" || fail '실제 codex 경로가 명령에 들어감'
run_sent
log_has "CALL=codex" || fail 'Codex가 실행되지 않음'
log_has "PWD=$TEAM_SKILLS_ROOT/dev" && log_has "CODEX_HOME=$TEAM_SKILLS_ROOT/dev/.codex-home" || fail 'Codex cwd/CODEX_HOME 불일치'
log_has "ARG=$PROJECT_DIR" && log_has "ARG=--add-dir" && log_has 'ARG=model_reasoning_effort="high"' && log_has "ARG=gpt-x" || fail 'Codex 인자 전달 불일치'
log_has "ARG=--dangerously-bypass-approvals-and-sandbox" || fail '권한 모드 유지 실패'
log_has 'ARG=check_for_update_on_startup=false' || fail '업데이트 확인 비활성 인자 누락(업데이트 메뉴가 기동을 막음)'
[ ! -e "$test_dir/pwned" ] || fail 'Codex 경로의 백틱이 명령으로 평가됨'
python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json" || fail 'hooks.json 오류'
: > "$FAKE_LOG"
run_hook_commands "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json"
log_has "CALL=log-hook" && log_has "ARG=dev" && log_has "ARG=$PROJECT_DIR" || fail 'Codex log-hook 인자 불일치'
log_has "CALL=say" && log_has "ARG=s:team-lead" || fail 'Codex Stop 훅 say 불일치'
[ ! -e "$test_dir/pwned" ] || fail 'Codex 훅에서 백틱이 평가됨'
check_hook_state_paths "$TEAM_SKILLS_ROOT/dev/.codex/hooks.json" codex
for d in busy say queue; do
    grep -qF -- "--add-dir '/state/o'\\''wner/$d'" "$test_dir/sent_cmd" || fail "Codex --add-dir에 $d 상태 경로 누락"
done
grep -qF "SAY_BUSY_DIR='/state/o'\\''wner/busy'" "$test_dir/sent_cmd" || fail 'Codex 기동 명령에 SAY_* export 누락'
# 역할 지침의 cd 안내도 올바르게 인용된다.
grep -F 'cd ' "$TEAM_SKILLS_ROOT/dev/AGENTS.md" | grep -qF "owner'\\''s" || fail 'AGENTS.md cd 안내 인용 오류'

# Codex: 준비 프롬프트 감지·신뢰 대화상자 처리·시간 초과 실패, /hooks 신뢰 처리 보존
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

# ── 상태 기반 모의 tmux: 남은 준비 화면, 지연된 기동·/hooks 입력·메뉴 ─────
st="$test_dir/st"
tmux() {
    # 기동 단계(남은 화면·지연 부팅·/hooks 입력·메뉴)를 파일 상태로 흉내 내는 모의 tmux.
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
                        # 훅 메뉴를 닫은 뒤에야 폴더 신뢰 대화상자가 뜬다(실측 하이브리드 code-reviewer)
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
    # 프로젝트 AGENTS.md가 지침 원본으로의 링크면 원본에 참조 줄을 쓰지 않는다(프로젝트 사본·ai-setup 원본 둘 다).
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
      # 하드 링크 별칭도 원본(두 템플릿·루트 AGENTS.md)을 바꾸지 못한다.
      for hl in "$SCRIPT_DIR/AGENTS.md" "$SCRIPT_DIR/team/common/AGENTS.md"; do
          PROJECT_DIR="$test_dir/lnkh"; rm -rf "$PROJECT_DIR"; mkdir -p "$PROJECT_DIR"; ln "$hl" "$PROJECT_DIR/AGENTS.md"; before="$(cat "$hl")"
          merge_team_md AGENTS.md codex x >/dev/null
          [ "$(cat "$hl")" = "$before" ] || fail "하드 링크 별칭으로 $hl 을 바꿈"
      done
      PROJECT_DIR="$test_dir/lnkh2"; rm -rf "$PROJECT_DIR"; mkdir -p "$PROJECT_DIR/team/common"; printf 'pc\n' > "$PROJECT_DIR/team/common/AGENTS.md"; ln "$PROJECT_DIR/team/common/AGENTS.md" "$PROJECT_DIR/AGENTS.md"
      merge_team_md AGENTS.md codex x >/dev/null
      [ "$(cat "$PROJECT_DIR/team/common/AGENTS.md")" = pc ] || fail '하드 링크 별칭으로 프로젝트 사본을 바꿈'
      # 예전 위치(team/project-root)의 ai-setup 원본을 가리키다 끊어진 링크는 새 원본으로 다시 걸고 성공으로 끝난다.
      PROJECT_DIR="$test_dir/lnkold"; rm -rf "$PROJECT_DIR"; mkdir -p "$PROJECT_DIR"; ln -s "$SCRIPT_DIR/team/project-root/AGENTS.md" "$PROJECT_DIR/AGENTS.md"
      merge_team_md AGENTS.md codex x >/dev/null || fail '끊어진 옛 원본 링크 병합이 실패로 끝남'
      [ "$(readlink "$PROJECT_DIR/AGENTS.md")" = "$SCRIPT_DIR/team/common/AGENTS.md" ] || fail '옛 원본 링크를 새 원본으로 다시 걸지 않음'
      [ ! -e "$SCRIPT_DIR/team/project-root" ] || fail '옛 위치 폴백이 생김'
      # 상대 경로 링크(../ 포함)로 같은 옛 원본을 가리켜도 다시 건다. 다른 이름의 끊어진 링크는 건드리지 않는다.
      PROJECT_DIR="$test_dir/lnkrel/p"; rm -rf "$test_dir/lnkrel"; mkdir -p "$PROJECT_DIR"
      ln -s "$(realpath --relative-to="$PROJECT_DIR" "$SCRIPT_DIR")/team/project-root/AGENTS.md" "$PROJECT_DIR/AGENTS.md"
      merge_team_md AGENTS.md codex x >/dev/null || fail '상대 경로 옛 원본 링크 병합이 실패로 끝남'
      [ "$(readlink "$PROJECT_DIR/AGENTS.md")" = "$SCRIPT_DIR/team/common/AGENTS.md" ] || fail '상대 경로 옛 원본 링크를 다시 걸지 않음'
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

# ── 인계 표 렌더링 (Phase 2) ────────────────────────────────────
(
    PROJECT_DIR="$test_dir/hproj" TEAM_DIR="$repo_dir/team" MEMBER_NAMES=(team-lead architect backend-developer code-reviewer)
    unset TEAM_MEMBER_NAMES
    mkdir -p "$PROJECT_DIR"; printf '# role body\n' > "$test_dir/role.md"
    render() { role_prompt_content "$test_dir/role.md" "$1" "$PROJECT_DIR"; }
    row() { grep -F "| $1 |" <<< "$2" || true; }   # 상황 칸으로 행을 찾는다
    be="$(render backend-developer)" ld="$(render team-lead)"
    expect_in '## 인계 (자동 생성)' "$be"
    expect_in '| 상황 | 발신 | 수신 | 형식 |' "$be"
    expect_not_in '# 역할 인계 표' "$be"
    expect_in '`Result: question`(진행 질문)' "$be"
    # ① backend-developer → architect(칸 값 backend-developer), * → * 질문 행, uiux-designer·frontend-developer 단독 행 없음
    expect_in '| backend-developer | architect |' "$(row 'phase 구현 완료 (화면 작업은 uiux-designer가 없을 때)' "$be")"
    expect_in '| * | * |' "$(row '진행 질문 (보고 아님)' "$be")"
    for r in 'UI/UX 명세 완료' '화면 구현 완료 → 화면 검수 요청' '리뷰 수정 완료, 화면 변경' '설계·계획 완료'; do
        [ -z "$(row "$r" "$be")" ] || fail "① backend-developer 섹션에 '$r' 행이 있음"
    done
    # ② 설계 이탈 판정의 수신 칸이 backend-developer/team-lead로 걸러진다
    expect_in '| architect | backend-developer/team-lead |' "$(row '설계 이탈 판정' "$be")"
    # ③ team-lead에는 남은 행이 모두 있고 frontend-developer → uiux-designer 행은 없다
    for r in '설계·계획 완료' '리뷰 승인' '코드 품질 수정요청' '교착 (같은 지적 2회 반려 후 미해소)' '설계 이탈 판정'; do
        [ -n "$(row "$r" "$ld")" ] || fail "③ team-lead 섹션에 '$r' 행이 없음"
    done
    for r in '화면 구현 완료 → 화면 검수 요청' 'UI/UX 명세 완료' '리뷰 수정 완료, 화면 변경'; do
        [ -z "$(row "$r" "$ld")" ] || fail "③ team-lead 섹션에 '$r' 행이 있음"
    done
    expect_in '| code-reviewer | team-lead |' "$(row '교착 (같은 지적 2회 반려 후 미해소)' "$ld")"
    # 인계 섹션은 team-lead 팀원 표 앞에 온다
    [[ "$ld" == *'## 인계 (자동 생성)'*'## 팀원 배분 (자동 생성)'* ]] || fail '인계 섹션이 팀원 표 뒤에 있음'
    # ④ 현재 팀 줄
    expect_in '현재 팀: team-lead, architect, backend-developer, code-reviewer' "$be"
    # ⑦ TEAM_MEMBER_NAMES가 있으면 그 명단으로 거른다(restart-role은 MEMBER_NAMES를 한 명으로 좁힌다)
    MEMBER_NAMES=(backend-developer) TEAM_MEMBER_NAMES=(team-lead architect backend-developer code-reviewer)
    expect_in '현재 팀: team-lead, architect, backend-developer, code-reviewer' "$(render backend-developer)"
    expect_in '| backend-developer | architect |' "$(row 'phase 구현 완료 (화면 작업은 uiux-designer가 없을 때)' "$(render backend-developer)")"
    MEMBER_NAMES=(team-lead architect backend-developer code-reviewer); unset TEAM_MEMBER_NAMES
    # ⑤ 프로젝트 team/handoffs.md가 저장소 파일보다 우선한다
    mkdir -p "$PROJECT_DIR/team"
    printf '# 제목\n프로젝트 인계 문단\n\n| 상황 | 발신 | 수신 | 형식 |\n| --- | --- | --- | --- |\n| 프로젝트 행 | backend-developer | team-lead | `x` |\n| 없는 역할 행 | uiux-designer | team-lead | `y` |\n' > "$PROJECT_DIR/team/handoffs.md"
    out="$(render backend-developer)"
    expect_in '프로젝트 인계 문단' "$out"; expect_in '| 프로젝트 행 | backend-developer | team-lead |' "$out"
    expect_not_in '없는 역할 행' "$out"; expect_not_in '# 제목' "$out"; expect_not_in '설계 이탈 판정' "$out"
    # ⑥ 두 파일이 모두 없으면 섹션이 없다
    rm "$PROJECT_DIR/team/handoffs.md"; TEAM_DIR="$test_dir/nohandoffs"
    expect_not_in '## 인계' "$(render backend-developer)"
    expect_not_in '## 인계' "$(render team-lead)"
)

# ── team-lead만 종료 신호 생략·팀원 배분 표를 갖는다 ──────────────────
(
    PROJECT_DIR="$test_dir/cproj" TEAM_DIR="$repo_dir/team" MEMBER_NAMES=(team-lead code-reviewer doc-verifier)
    unset TEAM_MEMBER_NAMES
    mkdir -p "$PROJECT_DIR"; printf '# role body\n' > "$test_dir/role.md"
    ld="$(role_prompt_content "$test_dir/role.md" team-lead "$PROJECT_DIR")"
    rs="$(role_prompt_content "$test_dir/role.md" code-reviewer "$PROJECT_DIR")"
    expect_in '| code-reviewer | say code-reviewer "..." |' "$ld"
    expect_not_in '| team-lead | say team-lead' "$ld"
    expect_not_in '## 조정 역할' "$ld"; expect_not_in '## 팀원 배분' "$rs"
    # team-lead만 자동 종료 신호를 보내지 않고, 다른 역할은 team-lead 주소로 보낸다.
    SESSION=demo BIN_DIR=/b BUSY_STATE_DIR=/s REPORT_STATE_DIR=/r
    stop_hook_cmd_for_role team-lead 0.0 k; expect_not_in '(자동)' "$STOP_HOOK_CMD"
    stop_hook_cmd_for_role code-reviewer 0.1 k; expect_in 'demo:team-lead' "$STOP_HOOK_CMD"
    expect_in 'stop-children' "$STOP_HOOK_CMD"; expect_not_in 'pgrep' "$STOP_HOOK_CMD"
    # 잘못된 STOP_CHILD_MAX_AGE는 기본값으로 바뀌어 훅 구문이 깨지지 않는다.
    STOP_CHILD_MAX_AGE='1; rm -rf x )' stop_hook_cmd_for_role code-reviewer 0.1 k
    bash -n <<< "$STOP_HOOK_CMD" || fail '잘못된 STOP_CHILD_MAX_AGE가 훅 구문을 깨뜨림'
    expect_not_in 'rm -rf x' "$STOP_HOOK_CMD"
)

# ── 공통 지침 주입·0번 파인 외 커밋 차단 ─────────────────────────
(
    PROJECT_DIR="$test_dir/gproj" TEAM_DIR="$test_dir/gteam" SCRIPT_DIR="$test_dir/gscript" MEMBER_NAMES=(team-lead code-reviewer)
    unset TEAM_MEMBER_NAMES
    mkdir -p "$PROJECT_DIR/team" "$TEAM_DIR" "$SCRIPT_DIR/lib"; printf '# role body\n' > "$test_dir/role.md"
    printf '핵심 지침본\n' > "$SCRIPT_DIR/lib/team-core.md"
    out="$(role_prompt_content "$test_dir/role.md" code-reviewer "$PROJECT_DIR")"
    expect_in '핵심 지침본' "$out"
    # 프로젝트 team/common.md와 team/comms.md는 읽지 않는다. 핵심 지침은 항상 한 번만 들어간다.
    printf '프로젝트 추가\n' > "$PROJECT_DIR/team/common.md"; printf '무시될 통신\n' > "$PROJECT_DIR/team/comms.md"
    out="$(role_prompt_content "$test_dir/role.md" code-reviewer "$PROJECT_DIR")"
    expect_in '핵심 지침본' "$out"; expect_not_in '프로젝트 추가' "$out"; expect_not_in '무시될 통신' "$out"
    [ "$(grep -c '핵심 지침본' <<< "$out")" = 1 ] || fail '핵심 지침이 중복됨'
    # 프로젝트 team/common.md가 있으면 설정 단계가 무시 경고를 낸다.
    grep -qF 'team/common.md 는 무시됩니다' "$script" || fail 'team/common.md 무시 경고 없음'
    # 0번 파인만 guard가 PATH에 없다.
    BIN_DIR=/b TEAM_PATH=/usr/bin
    [ "$(role_path team-lead)" = /usr/bin ] || fail 'team-lead PATH에 guard가 있음'
    [ "$(role_path code-reviewer)" = /b/guard:/usr/bin ] || fail '팀원 PATH에 guard가 없음'
    # guard는 커밋 계열만 막고 나머지는 실제 git으로 넘긴다.
    repo="$test_dir/grepo"; git init -q "$repo"
    g() { PATH="$repo_dir/bin/guard:$PATH" git "$@"; }
    g -C "$repo" status >/dev/null || fail 'guard가 git status를 막음'
    for c in commit merge rebase cherry-pick revert am pull commit-tree; do
        ! g -C "$repo" -c user.name=x "$c" -m x 2>/dev/null || fail "guard가 git $c를 통과시킴"
    done
    [ -z "$(git -C "$repo" log --oneline 2>/dev/null)" ] || fail 'guard 우회로 커밋이 생김'
    # guard 사본이 PATH에 둘이어도 서로를 exec하며 멈추지 않고 실제 git을 찾는다.
    mkdir -p "$test_dir/guard2"; cp "$repo_dir/bin/guard/git" "$test_dir/guard2/git"
    PATH="$test_dir/guard2:$repo_dir/bin/guard:$PATH" timeout 10 git -C "$repo" status >/dev/null \
        || fail 'guard 사본 둘이 PATH에 있을 때 git이 실패하거나 멈춤'
    # 표식 도입 전 구 guard 사본이 섞여 있어도 어느 순서든 멈추지 않는다.
    mkdir -p "$test_dir/guard3"; sed '/ai-setup-guard/d' "$repo_dir/bin/guard/git" > "$test_dir/guard3/git"; chmod +x "$test_dir/guard3/git"
    PATH="$repo_dir/bin/guard:$test_dir/guard3:$PATH" timeout 10 git -C "$repo" status >/dev/null || fail '신 guard 뒤 구 guard에서 실패하거나 멈춤'
    PATH="$test_dir/guard3:$repo_dir/bin/guard:$PATH" timeout 10 git -C "$repo" status >/dev/null || fail '구 guard 뒤 신 guard에서 실패하거나 멈춤'
    # 실제 git이 없으면 멈추지 않고 guard 메시지와 함께 127로 끝난다. guard가 쓰는 bash·dirname·grep만 PATH에 둔다.
    mkdir -p "$test_dir/tools"
    for c in bash dirname grep; do ln -sf "$(command -v "$c")" "$test_dir/tools/$c"; done
    tmo="$(command -v timeout)"; rc=0
    err="$(PATH="$test_dir/guard2:$repo_dir/bin/guard:$test_dir/tools" "$tmo" 10 "$repo_dir/bin/guard/git" status 2>&1 >/dev/null)" || rc=$?
    [ "$rc" = 127 ] || fail "실제 git이 없을 때 종료 코드 $rc (127 기대)"
    expect_in 'git을 찾을 수 없음' "$err"
)

# ── 하이브리드(MODE=hybrid): 자식 차단 훅과 역할 지침 덧붙임은 그 구성에서만 생긴다 ──
load_functions write_codex_role_agents   # 위에서 대역으로 바꾼 함수를 원본으로 되돌린다
mkdir -p "$TEAM_DIR/hybrid"; printf 'HYBRID-OVERLAY\n' > "$TEAM_DIR/hybrid/dev.md"
guard_hooks() { python3 -I -c 'import json,sys; h=json.load(open(sys.argv[1]))["hooks"]["PreToolUse"]; g=[e.get("matcher","-") for e in h if any("child-guard" in x["command"] for x in e["hooks"])]; print(len(g), *g)' "$1"; }
for mode in six hybrid; do
    TEAM_MODE="$mode"
    printf '%s\n' "$screen_ready" > "$screen_file"
    start_claude_in_pane s:0.1 claude-x dev high >/dev/null || fail "$mode Claude 기동 실패"
    got="$(guard_hooks "$RUNTIME_DIR/dev.settings.json")"
    want=0; [ "$mode" = six ] || want='2 Bash Agent|Task'
    [ "$got" = "$want" ] || fail "$mode Claude 자식 차단 훅: $got"
    want=0; [ "$mode" = six ] || want='1 Bash'
    core_line="$(head -1 "$repo_dir/lib/team-core.md")"
    if [ "$mode" = hybrid ]; then grep -q HYBRID-OVERLAY "$RUNTIME_DIR/dev.prompt.md" || fail '하이브리드 지침 없음'
        # 하이브리드 지침은 단독이다. 6인 역할 지침, 팀 핵심 지침, 인계 표를 붙이지 않는다.
        ! grep -qxF -e "$core_line" -e '# role' -e '## 인계 (자동 생성)' "$RUNTIME_DIR/dev.prompt.md" || fail '하이브리드 지침에 6인 지침이 섞임'
    else ! grep -q HYBRID-OVERLAY "$RUNTIME_DIR/dev.prompt.md" || fail '6인 구성에 하이브리드 지침이 붙음'
        grep -qxF -e "$core_line" "$RUNTIME_DIR/dev.prompt.md" || fail '6인 구성에 팀 핵심 지침 없음'; fi
    rm -rf "$TEAM_SKILLS_ROOT/hyb-$mode"
    write_codex_role_agents dev "$TEAM_SKILLS_ROOT/hyb-$mode" 0.1 key 2>/dev/null
    got="$(guard_hooks "$TEAM_SKILLS_ROOT/hyb-$mode/.codex/hooks.json")"
    [ "$got" = "$want" ] || fail "$mode Codex 자식 차단 훅: $got"
done
TEAM_MODE=six

# 하이브리드 team-lead 스킬은 리드, 설계, 구현 역할 스킬의 합집합이고, 자식 정의의 skills:는 모두 그 안에 있다
load_functions merge_hybrid_lead_skills
(
    source "$repo_dir/team/config.claude.sh"
    merge_hybrid_lead_skills; merge_hybrid_lead_skills   # 두 번 불러도 중복이 생기지 않는다
    lead=" ${CLAUDE_SUPERPOWERS_SKILL_SETS[team-lead]} "
    for r in team-lead architect backend-developer frontend-developer; do
        for sk in ${CLAUDE_SUPERPOWERS_SKILL_SETS[$r]}; do [[ "$lead" == *" $sk "* ]] || fail "하이브리드 리드 스킬에 $sk 없음"; done
    done
    [ "$(tr ' ' '\n' <<<"$lead" | sed '/^$/d' | sort | uniq -d)" = "" ] || fail "하이브리드 리드 스킬 중복: $lead"
    for f in "$repo_dir"/team/hybrid/agents/claude/*.md; do
        list="$(sed -n 's/^skills: \[\(.*\)\]$/\1/p' "$f" | tr -d ',')"
        for sk in $list; do [[ "$lead" == *" $sk "* ]] || fail "$(basename "$f") skills:의 $sk가 리드 cwd에 없음"; done
    done
    grep -q '^skills: \[writing-plans\]$' "$repo_dir/team/hybrid/agents/claude/hybrid-architect.md" || fail '설계 자식 skills: 없음'
)

printf 'setup-team 플러그인·재사용·기동 대기 테스트 통과\n'
