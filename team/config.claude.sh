# team/config.claude.sh — Claude 플러그인, 스킬 목록

# 대상 프로젝트에 같은 파일을 두면 이 파일 대신 그것만 쓴다(병합하지 않음).
# 모델은 members.conf에서 정한다.

# 마켓플레이스 이름 → GitHub 리포. Codex와 달리 내장 카탈로그가 없어 등록이 필요하다.
declare -A CLAUDE_PLUGIN_MARKETPLACES=(
    [claude-plugins-official]="anthropics/claude-plugins-official"
    [ponytail]="DietrichGebert/ponytail"
    [caveman]="JuliusBrussee/caveman"
)

# 플러그인은 통째로 현재 프로젝트의 local 범위(claude plugin install --scope local)에만 설치한다.
# superpowers는 Claude Code 내장 마켓플레이스(anthropic-plugin-directory)에서 받는다 — 등록 불필요.
CLAUDE_PLUGINS=(
    "superpowers@anthropic-plugin-directory"
    "serena@claude-plugins-official"
    "playwright@claude-plugins-official"
    "ponytail@ponytail"
    "caveman@caveman"
)

# gstack 스킬. 공식 설치본(~/.claude/skills/gstack)에서 프로젝트 .claude/skills/로 링크한다(git 로컬 제외).
# 브라우저를 쓰는 스킬(qa-only, diagram)은 Chromium이 필요하다.
CLAUDE_GSTACK_SKILLS=(spec plan-eng-review diagram qa-only health)
