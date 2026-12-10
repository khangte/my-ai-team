# team/config.codex.sh — Codex 역할별 플러그인·스킬 배분

# 대상 프로젝트에 같은 파일을 두면 이 파일 대신 그것만 쓴다(병합하지 않음).
# 모델은 members.conf에서 정하고 새 역할의 스킬·플러그인은 여기 배정한다.

# 마켓플레이스는 선언하지 않는다 — 내장 원격 카탈로그 openai-curated-remote를 쓴다.

# plugin@marketplace → 활성화할 역할. "*"는 모든 역할, 빈 값은 선택 스킬만 노출한다.
# 역할별 CODEX_HOME에서 기본 차단 후 배정 플러그인만 켠다.
# 원격 plugin list의 enabled 값은 이 역할별 설정을 반영하지 않는다.
declare -A CODEX_PLUGIN_ROLES=(
    ["superpowers@openai-curated-remote"]=""
    ["product-design@openai-curated-remote"]="uiux"
    ["open-design@openai-curated-remote"]="uiux"
    ["engineering-suite-ponytail@openai-curated-remote"]="architect backend frontend"
    ["caveman@openai-curated-remote"]="*"
)

# Playwright MCP를 켤 역할. 공식 카탈로그에 플러그인이 없어 역할별 config.toml에 MCP로 넣는다.
CODEX_PLAYWRIGHT_ROLES="frontend uiux"

# 역할 → superpowers 스킬. snapshot의 원본에서 필요한 것만 링크한다.
declare -A CODEX_SUPERPOWERS_SKILL_SETS=(
    [lead]="finishing-a-development-branch"
    [architect]="writing-plans"
    [uiux]=""
    [frontend]="systematic-debugging receiving-code-review verification-before-completion"
    [backend]="systematic-debugging receiving-code-review verification-before-completion"
    [reviewer]=""
    [writer]="receiving-code-review"
    [interviewer]="brainstorming"
    [researcher]=""
    [verifier]=""
)

# 역할 → gstack Codex 스킬. 설치본의 gstack- 접두어는 로더가 붙인다.
declare -A CODEX_GSTACK_SKILL_SETS=(
    [lead]="spec plan-eng-review"
    [architect]="diagram"
    [interviewer]="scrape browse"
    [uiux]="design-review design-html plan-design-review"
    [frontend]="qa-only"
    [backend]="health"
    [reviewer]="review"
)
