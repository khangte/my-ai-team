#!/bin/bash
# 서브에이전트 정의(.claude/agents)의 프론트매터와 setup-team.sh 복사 블록을 검사한다.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

shopt -s nullglob
agents=("$repo_dir"/.claude/agents/*.md)
[ "${#agents[@]}" -gt 0 ] || fail '서브에이전트 정의가 없음'
for f in "${agents[@]}"; do
    stem="$(basename "$f" .md)"
    [ "$(sed -n '1p' "$f")" = --- ] || fail "$stem: 프론트매터 시작(---) 없음"
    fm="$(awk 'NR>1 && /^---$/ {exit} NR>1' "$f")"
    [ -n "$fm" ] || fail "$stem: 프론트매터 닫힘(---) 없음"
    grep -qx "name: $stem" <<< "$fm" || fail "$stem: name이 파일 이름과 다름"
    grep -q '^description: .\+' <<< "$fm" || fail "$stem: description 없음"
    grep -q '^model: .\+' <<< "$fm" || fail "$stem: model 없음"
    grep -qE '^(tools|disallowedTools): .+' <<< "$fm" || fail "$stem: tools·disallowedTools 모두 없음"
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

# uiux 지침의 호출명이 배포되는 Codex 정의와 일치하는지 확인한다.
visual_agent="$repo_dir/.codex/agents/visual-reviewer.toml"
grep -qx 'name = "visual-reviewer"' "$visual_agent" || fail 'visual-reviewer 호출명 불일치'
grep -qF '`visual-reviewer`' "$repo_dir/team/roles/uiux.md" || fail 'uiux 지침에 visual-reviewer 호출명 없음'

# 복사 블록: 새 파일만 복사하고 git 제외 목록에 올리며, 기존 파일은 덮어쓰지 않는다.
block="$(sed -n '/^# 서브에이전트 정의/,/^fi$/p' "$repo_dir/setup-team.sh")"
[ -n "$block" ] || fail 'setup-team.sh에서 복사 블록을 찾지 못함'
copy() { mkdir -p "$1/.team"; SCRIPT_DIR="$repo_dir" PROJECT_DIR="$1" TEAM_SKILLS_ROOT="$1/.team" bash -ec 'declare -A USED_AGENTS=([claude]=1 [codex]=1); '"$block"; }

proj="$test_dir/proj"; mkdir -p "$proj/.claude/agents"; git -C "$proj" init -q
echo own > "$proj/.claude/agents/researcher.md"
copy "$proj"
[ "$(cat "$proj/.claude/agents/researcher.md")" = own ] || fail '기존 파일을 덮어씀'
for f in "${agents[@]}"; do [ -f "$proj/.claude/agents/$(basename "$f")" ] || fail "$(basename "$f") 복사 안 됨"; done
exclude="$proj/.git/info/exclude"
! grep -q 'researcher.md' "$exclude" || fail '기존 파일을 제외 목록에 올림'
grep -qx '/.claude/agents/test-runner.md' "$exclude" || fail '복사한 파일이 제외 목록에 없음'
copy "$proj"
[ "$(grep -c 'test-runner.md' "$exclude")" = 1 ] || fail '제외 목록에 중복 등록'

# 복사한 그대로인 파일은 원본이 바뀌면 갱신하고, 사용자가 고친 파일은 그대로 둔다.
src="$test_dir/src"; mkdir -p "$src/.claude/agents"; cp "${agents[@]}" "$src/.claude/agents/"
copy_from() { mkdir -p "$1/.team"; SCRIPT_DIR="$src" PROJECT_DIR="$1" TEAM_SKILLS_ROOT="$1/.team" bash -ec 'declare -A USED_AGENTS=([claude]=1 [codex]=1); '"$block"; }
up="$test_dir/up"; mkdir "$up"; copy_from "$up"
echo edited >> "$up/.claude/agents/browser-checker.md"
echo v2 >> "$src/.claude/agents/test-runner.md"; echo v2 >> "$src/.claude/agents/browser-checker.md"
copy_from "$up"
cmp -s "$src/.claude/agents/test-runner.md" "$up/.claude/agents/test-runner.md" || fail '복사본이 새 버전으로 갱신 안 됨'
[ "$(tail -1 "$up/.claude/agents/browser-checker.md")" = edited ] || fail '사용자가 고친 파일을 덮어씀'
echo v3 >> "$src/.claude/agents/test-runner.md"; copy_from "$up"
cmp -s "$src/.claude/agents/test-runner.md" "$up/.claude/agents/test-runner.md" || fail '두 번째 갱신 안 됨'

for f in "${codex_agents[@]}"; do [ -f "$proj/.codex/agents/$(basename "$f")" ] || fail "$(basename "$f") Codex 정의 복사 안 됨"; done
grep -qx "/.codex/agents/$(basename "${codex_agents[0]}")" "$exclude" || fail 'Codex 정의가 제외 목록에 없음'

# git이 아닌 프로젝트에서도 복사는 된다. ai-setup 자체에는 복사하지 않는다.
mkdir "$test_dir/plain"; copy "$test_dir/plain"
[ -f "$test_dir/plain/.claude/agents/researcher.md" ] || fail 'git 아닌 프로젝트에 복사 안 됨'
before="$(ls -A "$repo_dir/.claude/agents")"; excl_before="$(cat "$repo_dir/.git/info/exclude" 2>/dev/null || true)"
copy "$repo_dir"
[ "$before" = "$(ls -A "$repo_dir/.claude/agents")" ] || fail '저장소 자체에 복사함'
[ "$excl_before" = "$(cat "$repo_dir/.git/info/exclude" 2>/dev/null || true)" ] || fail '저장소 제외 목록을 바꿈'

echo 'agents tests passed'
