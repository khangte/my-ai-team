# team/config.codex.sh — Codex 플러그인, 스킬 목록

# 대상 프로젝트에 같은 파일을 두면 이 파일 대신 그것만 쓴다(병합하지 않음).
# 모델은 members.conf에서 정한다.

# 마켓플레이스는 선언하지 않는다 — 내장 원격 카탈로그 openai-curated-remote를 쓴다.

# 1번 파인(Codex)의 격리 CODEX_HOME(.team/codex/.codex-home)에 목록 전체를 설치하고 켠다.
# Codex 플러그인 설치에는 scope 옵션이 없어 전역 ~/.codex는 건드리지 않는다.
# Playwright MCP는 공식 카탈로그에 플러그인이 없어 config.toml에 MCP로 넣는다(setup-team.sh).
CODEX_PLUGINS=(
    "superpowers@openai-curated-remote"
    "product-design@openai-curated-remote"
    "open-design@openai-curated-remote"
    "engineering-suite-ponytail@openai-curated-remote"
    "caveman@openai-curated-remote"
)

# 플러그인이 아닌 개별 스킬. SKILL.md가 있는 폴더 경로를 적으면 격리 CODEX_HOME의 skills/에 링크한다.
# 상대 경로는 프로젝트 루트 기준이다. 예: CODEX_SKILLS=(~/my-skills/review team/skills/my-skill)
CODEX_SKILLS=()
