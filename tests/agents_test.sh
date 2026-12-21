#!/bin/bash
# 서브에이전트 정의(.claude/agents)의 프론트매터와 setup-team.sh 복사 블록을 검사한다.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

shopt -s nullglob
base_agents=("$repo_dir"/.claude/agents/*.md)
agents=("${base_agents[@]}")
[ "${#agents[@]}" -gt 0 ] || fail '서브에이전트 정의가 없음'
for f in "${agents[@]}"; do
    stem="$(basename "$f" .md)"
    [ "$(sed -n '1p' "$f")" = --- ] || fail "$stem: 프론트매터 시작(---) 없음"
    fm="$(awk 'NR>1 && /^---$/ {exit} NR>1' "$f")"
    [ -n "$fm" ] || fail "$stem: 프론트매터 닫힘(---) 없음"
    grep -qx "name: $stem" <<< "$fm" || fail "$stem: name이 파일 이름과 다름"
    grep -q '^description: .\+' <<< "$fm" || fail "$stem: description 없음"
    grep -q '^model: .\+' <<< "$fm" || fail "$stem: model 없음"
    grep -qE '^(tools|disallowedTools): .+' <<< "$fm" || fail "$stem: tools, disallowedTools 모두 없음"
done

# Codex 서브에이전트(.codex/agents/*.toml): 필수 필드와 모델 지정을 확인한다.
codex_agents=("$repo_dir"/.codex/agents/*.toml)
[ "${#codex_agents[@]}" -gt 0 ] || fail 'Codex 서브에이전트 정의가 없음'
for f in "${codex_agents[@]}"; do
    stem="$(basename "$f" .toml)"
    grep -q '^name = ".\+"' "$f" || fail "$stem: name 없음"
    grep -q '^description = ".\+"' "$f" || fail "$stem: description 없음"
    grep -q '^developer_instructions = ' "$f" || fail "$stem: developer_instructions 없음"
    grep -q '^model = ".\+"' "$f" || fail "$stem: model 없음"
done

# design-qa 호출명이 배포되는 Codex 정의와 일치하는지 확인한다.
visual_agent="$repo_dir/.codex/agents/design-qa.toml"
grep -qx 'name = "design-qa"' "$visual_agent" || fail 'design-qa 호출명 불일치'

# 두 공급자의 researcher는 같은 보고 형식을 쓰며 Codex 역할에서 직접 호출한다.
codex_researcher="$repo_dir/.codex/agents/researcher.toml"
grep -qx 'name = "researcher"' "$codex_researcher" || fail 'Codex researcher 호출명 불일치'
research_report() { sed -n '/^## 보고 형식/,$p' "$1" | sed '/^"""$/d'; }
diff -u <(research_report "$repo_dir/.claude/agents/researcher.md") \
    <(research_report "$codex_researcher") || fail 'researcher 보고 형식 불일치'
# 복사 블록: 새 파일만 복사하고 git 제외 목록에 올리며, 기존 파일은 덮어쓰지 않는다.
block="$(sed -n '/^git_exclude_add() {$/,/^}$/p;/^# 서브에이전트 정의/,/^fi$/p' "$repo_dir/setup-team.sh")"
[ -n "$block" ] || fail 'setup-team.sh에서 복사 블록을 찾지 못함'
copy() { mkdir -p "$1/.team"; TEAM_DIR="$repo_dir/team" SCRIPT_DIR="$repo_dir" PROJECT_DIR="$1" TEAM_SKILLS_ROOT="$1/.team" bash -ec 'declare -A USED_AGENTS=([claude]=1 [codex]=1); '"$block"; }

proj="$test_dir/proj"; mkdir -p "$proj/.claude/agents"; git -C "$proj" init -q
echo own > "$proj/.claude/agents/researcher.md"
copy "$proj"
[ "$(cat "$proj/.claude/agents/researcher.md")" = own ] || fail '기존 파일을 덮어씀'
for f in "${base_agents[@]}"; do [ -f "$proj/.claude/agents/$(basename "$f")" ] || fail "$(basename "$f") 복사 안 됨"; done
exclude="$proj/.git/info/exclude"
! grep -q 'researcher.md' "$exclude" || fail '기존 파일을 제외 목록에 올림'
grep -qx '/.claude/agents/test-engineer.md' "$exclude" || fail '복사한 파일이 제외 목록에 없음'
copy "$proj"
[ "$(grep -c 'test-engineer.md' "$exclude")" = 1 ] || fail '제외 목록에 중복 등록'

# 복사한 그대로인 파일은 원본이 바뀌면 갱신하고, 사용자가 고친 파일은 그대로 둔다.
src="$test_dir/src"; mkdir -p "$src/.claude/agents"; cp "${base_agents[@]}" "$src/.claude/agents/"
copy_from() { mkdir -p "$1/.team"; TEAM_DIR="$repo_dir/team" SCRIPT_DIR="$src" PROJECT_DIR="$1" TEAM_SKILLS_ROOT="$1/.team" bash -ec 'declare -A USED_AGENTS=([claude]=1 [codex]=1); '"$block"; }
up="$test_dir/up"; mkdir "$up"; copy_from "$up"
echo edited >> "$up/.claude/agents/web-qa.md"
echo v2 >> "$src/.claude/agents/test-engineer.md"; echo v2 >> "$src/.claude/agents/web-qa.md"
copy_from "$up"
cmp -s "$src/.claude/agents/test-engineer.md" "$up/.claude/agents/test-engineer.md" || fail '복사본이 새 버전으로 갱신 안 됨'
[ "$(tail -1 "$up/.claude/agents/web-qa.md")" = edited ] || fail '사용자가 고친 파일을 덮어씀'
echo v3 >> "$src/.claude/agents/test-engineer.md"; copy_from "$up"
cmp -s "$src/.claude/agents/test-engineer.md" "$up/.claude/agents/test-engineer.md" || fail '두 번째 갱신 안 됨'

for f in "$repo_dir"/.codex/agents/*.toml; do [ -f "$proj/.codex/agents/$(basename "$f")" ] || fail "$(basename "$f") Codex 정의 복사 안 됨"; done
grep -qx "/.codex/agents/$(basename "${codex_agents[0]}")" "$exclude" || fail 'Codex 정의가 제외 목록에 없음'
grep -qx 'model: claude-sonnet-5-5' "$proj/.claude/agents/frontend.md" || fail 'Sonnet 고정 frontend 복사 안 됨'
[ -f "$proj/.codex/agents/design-qa.toml" ] || fail 'Codex design-qa 복사 안 됨'
[ -f "$proj/.codex/agents/ui-designer.toml" ] && grep -qx 'name = "ui-designer"' "$proj/.codex/agents/ui-designer.toml" || fail 'Codex ui-designer 복사 안 됨'

# Codex만 기동하는 프로젝트에서도 researcher 정의를 배포한다.
codex_only="$test_dir/codex-only"
mkdir -p "$codex_only/.team"
TEAM_DIR="$repo_dir/team" SCRIPT_DIR="$repo_dir" PROJECT_DIR="$codex_only" TEAM_SKILLS_ROOT="$codex_only/.team" \
    bash -ec 'declare -A USED_AGENTS=([codex]=1); '"$block"
cmp -s "$codex_researcher" "$codex_only/.codex/agents/researcher.toml" || fail 'Codex 전용 프로젝트에 researcher 복사 안 됨'
[ ! -e "$codex_only/.claude/agents/researcher.md" ] || fail 'Codex 전용 프로젝트에 Claude 정의를 복사함'

# .claude나 .claude/agents가 symlink면 링크 대상에 쓰지 않고 경고한다.
for link in .claude .claude/agents; do
    lp="$test_dir/link-${link//\//-}"; target="$test_dir/target-${link//\//-}"
    mkdir -p "$target" "$lp/$(dirname "$link")"; ln -s "$target" "$lp/$link"
    out="$(copy "$lp")"
    [ -z "$(ls -A "$target")" ] || fail "$link symlink 대상에 씀"
    grep -q 'symlink' <<< "$out" || fail "$link symlink 경고 없음"
    [ -f "$lp/.codex/agents/researcher.toml" ] || fail "$link symlink 때 Codex 복사까지 건너뜀"
done

# git이 아닌 프로젝트에서도 복사는 된다.
mkdir "$test_dir/plain"; copy "$test_dir/plain"
[ -f "$test_dir/plain/.claude/agents/researcher.md" ] || fail 'git 아닌 프로젝트에 복사 안 됨'

# ai-setup 자체가 대상이면(사본에서 시험) 원본이 그 자리에 있으므로 아무것도 복사하거나 제외 목록에 올리지 않는다.
self="$test_dir/self"; mkdir "$self"; cp -r "$repo_dir/.claude" "$repo_dir/.codex" "$repo_dir/team" "$self/"; git -C "$self" init -q
mkdir -p "$self/.team"
TEAM_DIR="$self/team" SCRIPT_DIR="$self" PROJECT_DIR="$self" TEAM_SKILLS_ROOT="$self/.team" \
    bash -ec 'declare -A USED_AGENTS=([claude]=1 [codex]=1); '"$block"
! grep -q agents "$self/.git/info/exclude" 2>/dev/null || fail '자체 대상인데 제외 목록에 올림'
for f in "${base_agents[@]}"; do cmp -s "$f" "$self/.claude/agents/$(basename "$f")" || fail "자체 대상에서 $(basename "$f")가 바뀜"; done

echo 'agents tests passed'
