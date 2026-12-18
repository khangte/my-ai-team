# 역할별 스킬·플러그인 배분 근거

> README의 "역할별 스킬·플러그인" 절 상세. 배분 표와 제외 이유를 모아 둔다.

> gstack은 Claude·Codex 모두 역할별로 배분한다. Claude는 아래 표, Codex는 **Codex gstack** 절을 본다.

## 역할별 스킬 제한

공급자마다 방식이 다르다. 아래는 Claude 기준이고, Codex는 아래 "Codex 파인 스킬" 절을 본다.

- 문제: gstack setup은 스킬 수십 개를 `~/.claude/skills/`에 전부 설치하고, 그 frontmatter가 파인이 뜰 때마다
  시스템 프롬프트에 포함됨 → 구성한 모든 파인 × 매 턴이라 고정비가 큰데, 대부분은 역할과 무관한 스킬
- 해결: `~/.claude/skills`는 유저 전역이라 파인별 구성이 불가하므로, `setup-team.sh`가 파인마다
  `.team/{역할}/.claude/skills`에 **필요한 스킬만 심볼릭 링크**하고 그 디렉터리를 cwd로 실행,
  `--setting-sources project`로 유저 전역·플러그인 스킬은 차단

| 역할      | gstack 스킬 (`CLAUDE_GSTACK_SKILL_SETS`)          | superpowers 스킬 (`CLAUDE_SUPERPOWERS_SKILL_SETS`)                         |
| --------- | ------------------------------------------------- | -------------------------------------------------------------------------- |
| team-lead      | `spec` `plan-eng-review`                          | `finishing-a-development-branch`                                           |
| architect | `diagram`                                         | `writing-plans`                                                            |
| uiux-designer      | `design-review` `design-html` `plan-design-review` | -                                                                          |
| frontend-developer  | `qa-only`                                         | `systematic-debugging` `receiving-code-review` `verification-before-completion` |
| backend-developer   | `health`                                          | `systematic-debugging` `receiving-code-review` `verification-before-completion` |
| code-reviewer  | `review`                                          | -                                                                          |
| tech-writer    | -                                                 | `receiving-code-review`                                                    |
| doc-verifier  | -                                                 | -                                                                          |

- 설치: gstack을 배정받은 Claude 역할이 있으면 공식 위치 `~/.claude/skills/gstack`에 공식 `./setup --host claude`로 설치한다.
  이미 설치돼 있으면 건드리지 않고, 갱신은 gstack 자체 업데이트(`/gstack-upgrade`)에 맡긴다. 설치에는 bun이 필요하다.
- 공식 setup은 전역 `~/.claude/skills/`에 스킬을 펼치고 `~/.claude/settings.json`에 훅을 등록하지만,
  팀 파인은 `--setting-sources project`로 실행하므로 둘 다 로드되지 않는다. 파인에는 원본 스킬 디렉터리 링크만 들어간다.
- `plan-design-review`는 uiux-designer가 구현 전 계획의 화면·흐름을 점검하는 데 쓴다. 대화형 질문은 team-lead를 거친다.
- `verification-before-completion`은 frontend-developer·backend-developer가 검증 출력 없이 완료를 보고하지 않도록 넣었다.

- `spec`·`plan-eng-review`는 사용자에게 직접 묻는 대화형 스킬이라, 사용자와 대화하는 유일한 파인인 team-lead에 둔다
  (모호한 요청 → team-lead `spec` → architect `writing-plans` → team-lead `plan-eng-review` → backend-developer)
- 실측(commerce-data-platform, 11일) 결과 역할 지침의 `## 스킬`에 사용 조건이 없는 스킬은 한 번도 호출되지 않았다.
  그래서 배정한 스킬은 `team/roles/{역할}.md`에 언제 쓰는지 함께 적고, 호출 0회였던 `document-generate`·`qa`·`learn`은 뺐다

gstack `investigate`는 superpowers `systematic-debugging`과 교리·4단계 구성이
문구까지 거의 같은 순수 중복이라 어느 역할에도 주지 않는다. 크기는 6.6배
(62.6KB 대 9.5KB)인데 디버깅 실체는 뒤쪽 ~250줄뿐이고, 본문의 gstack 경로 참조
92곳과 frontmatter의 훅·gbrain 쿼리는 파인에서 동작하지 않는다.
근거: `docs/architect-review/8_ecc-skill-overlap-review.md` §5

uiux-designer의 `design-consultation`도 같은 이유로 뺐다 — 아래 `frontend-design`과
"팔레트·타이포·레이아웃을 정한다"는 역할이 겹치는데, 71KB(1,258줄) 중 앞 861줄이
gstack 보일러플레이트라 실제 디자인 지침은 32%뿐이다. 웹 리서치 절차가 빠지지만
현재는 UI/UX uiux-designer가 레퍼런스 조사까지 담당한다.

### superpowers 스킬

[superpowers](https://github.com/obra/superpowers)는 gstack과 달리 **플러그인**이라
`--setting-sources project`에 통째로 차단된다. 그래서 gstack과 같은 방식으로
역할별 필요한 것만 `.team/{역할}/.claude/skills`에 링크해 되살린다
(`team/config.claude.sh`의 `CLAUDE_SUPERPOWERS_SKILL_SETS`).

| 역할      | 배정 스킬                                        |
| --------- | ------------------------------------------------ |
| team-lead      | `finishing-a-development-branch`                 |
| architect | `writing-plans`                                  |
| backend-developer | `systematic-debugging` `receiving-code-review`   |
| frontend-developer  | `systematic-debugging` `receiving-code-review`   |
| tech-writer    | `receiving-code-review`                          |

- uiux-designer·code-reviewer는 배정 없음. interview-prep의 doc-verifier는 superpowers 배정이 없다. researcher는 서브에이전트라 스킬을 배정하지 않는다.
- interview-prep: tech-writer는 doc-verifier 지적 처리에 `receiving-code-review`를 쓴다. gstack 배정은 없다. doc-verifier는 Chromium 없이 기본 웹 조회로 출처를 확인한다.
- gstack은 래퍼의 `SKILL.md`만 링크하지만, superpowers는 `references/` 등 하위 파일을
  런타임에 읽으므로 **스킬 디렉터리를 통째로** 링크한다
- 플러그인 설치 경로에 버전 디렉터리가 끼므로(`.../superpowers/6.2.0/skills`)
  경로를 고정하지 않고 최신 버전을 골라 쓴다. 미설치면 경고만 내고 넘어간다

배정에서 뺀 것과 그 이유:

| 스킬                                                        | 제외 이유                                                           |
| ----------------------------------------------------------- | ------------------------------------------------------------------- |
| `dispatching-parallel-agents` `subagent-driven-development` | 구성한 파인이 이미 병렬 실행 단위 — 파인 대신 서브에이전트를 띄운다 |
| `requesting-code-review`                                    | 리뷰어 서브에이전트를 띄우게 되어 code-reviewer 파인이 논다              |
| `using-git-worktrees`                                       | 구성한 파인이 같은 워킹트리를 공유하는 구조와 충돌                  |
| `using-superpowers`                                         | "1%라도 해당되면 무조건 스킬 호출" — 전 파인 고정비만 늘어남        |
| `executing-plans` `writing-skills`                          | 각각 별도 세션 실행 전제 / 팀 업무 아님                             |
| `brainstorming`                                             | 사용자와 대화하는 스킬이라 `say`로만 소통하는 파인과 맞지 않음. 모호한 요청 정리는 team-lead의 gstack `spec`이 맡는다. |
| `test-driven-development`                                   | `writing-plans` 계획서에 테스트 우선 단계가 이미 들어 있음. 규칙은 `team/roles/backend-developer.md`의 "테스트 원칙"에 문장으로 남김 |
| `verification-before-completion`                            | 핵심 규칙이 `team/roles/code-reviewer.md`의 "승인 전 검증"과 같아 스킬 없이 지켜짐(실측 호출 0회, 직접 실행 검증 138회) |

이 스킬들은 단독 실행을 전제로 쓰여 있어(사용자에게 직접 승인 요청, 서브에이전트 dispatch 등)
그대로 두면 팀 구조와 어긋난다. 그래서 각 `team/roles/{역할}.md`의 "## 스킬" 절에서 팀 규칙으로
바꿔 읽도록 명시했다 — 예로 `writing-plans`의 서브에이전트·worktree 실행 선택지 대신 team-lead에게 계획을 보고한다.

역할 경계: **테스트 우선 사이클(red→구현→green)까지 backend-developer**,
**커버리지·품질 최종 판정은 code-reviewer**.

### Codex 파인 스킬

Codex 파인(기본 구성에서 architect·uiux-designer·code-reviewer)은 앞 절의 Claude용 스킬·플러그인을 읽지 못한다.
`team/config.claude.sh`의 각 역할 항목은 그 역할을 Claude로 돌릴 때만 적용되고,
Codex 파인의 플러그인·스킬은 `team/config.codex.sh`가 따로 정한다. 형식은 `config.claude.sh`와 같다
(`CODEX_PLUGIN_ROLES`는 플러그인 → 역할, `CODEX_GSTACK_SKILL_SETS`·`CODEX_SUPERPOWERS_SKILL_SETS`는 역할 → 스킬).

| 역할      | Codex에서 받는 것                                                              |
| --------- | ------------------------------------------------------------------------------ |
| 전체      | `caveman@openai-curated-remote` (플러그인)                                      |
| team-lead      | `superpowers`의 `finishing-a-development-branch` (스킬 링크)                    |
| architect | `superpowers`의 `writing-plans` (스킬 링크)                                     |
| backend-developer | `superpowers`의 `systematic-debugging` `receiving-code-review` `verification-before-completion` (스킬 링크), `engineering-suite-ponytail@openai-curated-remote` (플러그인) |
| frontend-developer  | `superpowers`의 `systematic-debugging` `receiving-code-review` `verification-before-completion` (스킬 링크), `engineering-suite-ponytail@openai-curated-remote` (플러그인) |
| architect | `engineering-suite-ponytail@openai-curated-remote` (플러그인) |
| uiux-designer | `product-design@openai-curated-remote`·`open-design@openai-curated-remote` (디자인·화면 검수 플러그인) |

`CODEX_PLUGIN_ROLES`의 키는 `codex plugin list --available`에 나오는 실제 pluginId를 그대로 적는다
(현재 카탈로그는 `openai-curated-remote`). superpowers 스킬 링크는 공식 marketplace snapshot
(`~/.codex/.tmp/plugins`)에서 가져온다.

### Codex gstack

Codex 역할에 `CODEX_GSTACK_SKILL_SETS` 배정이 있으면 공식 `./setup --host codex`를 실행합니다. 소스와 설치본은 `.team/_assets/gstack`에 보관하고 이후 기동에서 재사용합니다. 실행 파인에는 설치본의 `gstack-*` 디렉터리 중 배정한 항목만 링크합니다. 설치기가 만든 gstack 훅은 자산 홈에 있으며, 실행 파인의 메시징 훅 설정과 분리됩니다. gstack의 Codex 지원 등급은 실험적입니다. [공식 호스트 안내](https://github.com/garrytan/gstack#other-ai-agents)

| 역할 | gstack 스킬 |
| --- | --- |
| team-lead | `spec`, `plan-eng-review` |
| architect | `diagram` |
| uiux-designer | `design-review`, `design-html`, `plan-design-review` |
| frontend-developer | `qa-only` |
| backend-developer | `health` |
| code-reviewer | `review` |

표는 해당 역할을 **Codex 모델로 실행할 때** 적용됩니다. 프로젝트별 `team/config.codex.sh`에서 배열을 비우면 gstack을 생략할 수 있습니다. 최초 설치에는 Git과 네트워크가 필요하며, 브라우저 스킬은 Chromium 실행에 필요한 시스템 라이브러리가 있어야 합니다.

Codex 공식 카탈로그를 기준으로 Claude 기능의 대체재를 다음처럼 사용한다.

| 기존 기능                                   | Codex 네이티브 대체재                                     | 적용 방침                                        |
| ------------------------------------------- | --------------------------------------------------------- | ------------------------------------------------ |
| Superpowers `brainstorming`·`writing-plans` | `superpowers`의 동명 스킬                                 | architect를 Codex로 돌릴 때 `CODEX_SUPERPOWERS_SKILL_SETS`에 선언(기본 배정은 `writing-plans`, `brainstorming`은 미배정) |
| FigJam 산출물 | `figma@openai-curated-remote`의 `figma-generate-diagram` | FigJam을 쓰는 프로젝트에서만 역할별 전체 설치 |
| 문서 기반 spec → plan/task                  | `notion@openai-curated-remote`의 `notion-spec-to-implementation` | Notion이 source of truth일 때만 역할별 전체 설치 |
| GitHub issue/PR 문맥                        | `github@openai-curated-remote`                                 | 로컬 저장소만 쓰면 불필요                        |
| lifecycle hook                              | Codex 네이티브 hooks                                      | 이 저장소가 `SessionStart`·`Stop`을 자동 생성    |
| Serena·독립 plan review     | 정확한 공식 대체재 없음                                   | Codex 기본 저장소 도구와 architect 지침으로 수행 |

`CODEX_SUPERPOWERS_SKILL_SETS`에 선언하면 `setup-team.sh`가 superpowers에서 그 스킬만 찾아
`.team/{역할}/.agents/skills`에 링크한다. 전체 플러그인에 포함된 나머지 스킬은 그 역할에 보이지 않는다.
역할 지침(`team/roles/{역할}.md`)의 팀 규칙이 스킬의 단독 세션 지침보다 우선한다.

각 Codex 파인은 `.team/{역할}/.codex-home`을 `CODEX_HOME`으로 사용한다. 인증, Codex 시스템
스킬, 공식 marketplace 카탈로그만 공유하고 plugin 활성화 config·설치 cache는 역할마다
분리하므로, 사용자 전역에 설치된 플러그인이나 다른 파인의 플러그인이 들어오지 않는다.
connector·MCP·hook까지 필요한 전체 플러그인은 프로젝트의 `team/config.codex.sh`에서
역할별로 선언한다.

```bash
# <프로젝트>/team/config.codex.sh
declare -A CODEX_PLUGIN_ROLES=(
    ["figma@openai-curated-remote"]="architect"
    ["notion@openai-curated-remote"]="architect"
)
declare -A CODEX_SUPERPOWERS_SKILL_SETS=(
    [architect]="brainstorming writing-plans"
)
```

전체 플러그인 설치도 해당 역할의 격리된 홈에만 적용된다. 외부 connector를 쓰는 플러그인은
서비스 인증이 별도로 필요할 수 있으며, 미인증·설치 실패는 경고하고 나머지 팀 준비를 계속한다.

### UI/UX 설계와 프론트엔드 구현

- uiux-designer는 디자인·레퍼런스 조사·명세·화면 검수를 담당하고 프로덕션 코드를 작성하지 않는다.
- frontend-developer는 명세를 구현하고 브라우저에서 검증한다. 디버깅·리뷰 수용 스킬과 Ponytail을 배정한다.
- Codex 디자인 플러그인은 uiux-designer에만 배정한다. frontend-developer에는 디자인 플러그인을 자동으로 추가하지 않는다.
- Claude uiux-designer에는 현재 별도 디자인 플러그인을 배정하지 않는다. 프로젝트에서 필요하면 배분표를 재정의한다.
- uiux-designer 명세가 있는 구현은 frontend-developer → uiux-designer 화면 검수 → team-lead(phase 작업은 architect)로 보고하고, 그 뒤 team-lead가 code-reviewer 코드 리뷰를 배분한다.
- 렌더링 수단은 frontend-developer·uiux-designer에 배정한 Playwright MCP다. Claude는 `playwright@claude-plugins-official` 플러그인, Codex는 공식 카탈로그에 플러그인이 없어 `CODEX_PLAYWRIGHT_ROLES`로 역할별 `config.toml`에 MCP를 넣는다. 양쪽 모두 헤드리스 Chromium을 쓰고 `setup-team.sh`가 기동 시 브라우저를 설치한다.
- Playwright MCP를 쓸 수 없거나 dev 서버를 띄울 수 없으면 uiux-designer가 team-lead에 차단으로 보고한다.
- `CODEX_FULL_ACCESS=0`으로 띄우면 승인 정책이 `never`가 되어 Codex 파인의 Playwright MCP 호출이 막힌다.
- uiux-designer가 없으면 frontend-developer가 기존 디자인 기준으로 사소한 수정을 처리하고, 새 흐름·기준이 필요하면 team-lead를 거쳐 사용자에게 uiux-designer 활성화를 요청한다.

제한 대상이 아닌 것:

- claude 빌트인 스킬
- `$PROJECT_DIR/.claude/skills`의 공용 스킬
- 위 둘은 모든 파인이 그대로 사용, 자세한 근거와 예외는 `setup-team.sh`의 `[4/7]` 섹션 주석 참조
- 전역 규칙(`~/.claude/rules/`, `~/.claude/CLAUDE.md`)도 **대상 프로젝트가 홈 아래에 있으면** 차단되지 않고 그대로 로드됨
  — `--setting-sources project`의 규칙 차단은 cwd가 홈 밖일 때만 성립(실측). 즉 `/mnt/c/...` 같은 홈 밖 프로젝트로 팀을
  띄우면 파인이 전역 규칙 없이 뜨므로, 그쪽에 의존하는 지침이 있으면 프로젝트 `CLAUDE.md`로 옮겨야 함

스킬 제한 절감량은 [token-cost.md](token-cost.md) 참조.

## 역할별 플러그인 활성화 (Claude)

Codex의 플러그인 배분은 위 "Codex 파인 스킬" 절의 `CODEX_PLUGIN_ROLES`가 맡는다.

- 문제: caveman·ponytail·serena는 유저 전역 `~/.claude/settings.json`의 `enabledPlugins`로 켜지는데,
  파인은 `--setting-sources project`로 뜨는 탓에 이 전역 설정을 못 읽음 → 방치하면 **세 플러그인이
  파인에서 전혀 걸리지 않음**(실측 확인)
- 해결: `setup-team.sh`의 `[3/7]`이 플러그인을 설치하고, 파인 실행 시 `--settings`에
  `enabledPlugins`·`extraKnownMarketplaces`를 역할별로 명시 주입(`team/config.claude.sh`의
  `CLAUDE_PLUGIN_ROLES` 배열이 배분을 결정)

실측 파인당 고정비 — `ponytail` ~2.2K tok / `caveman` ~3.9K tok / `serena` ~6K tok.
활성 파인 수만큼 매 턴 반복되는 비용이므로, 쓰지 않을 역할에는 주지 않는다.

| 플러그인        | 배분                          | 이유                                                                                                                                                        |
| --------------- | ----------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| caveman         | team-lead                       | 현재 Claude 배분표는 team-lead만 활성화한다. Codex는 전 역할에 배정한다           |
| ponytail        | architect·backend-developer·frontend-developer                   | 설계의 불필요한 추상화와 구현의 과잉 복잡성을 줄인다      |
| playwright      | frontend-developer·uiux-designer                 | 구현 화면 검증과 화면 검수에 필요한 렌더링 수단이다 |
| serena          | architect·backend-developer·frontend-developer·code-reviewer | 설계·구현·리뷰의 심볼 탐색용. 고정비가 가장 커서(MCP 툴 정의 30개) 심볼 탐색이 적은 team-lead·uiux-designer는 뺀다 |
| superpowers     | 없음(`enabledPlugins` 미주입) | 앞의 "superpowers 스킬" 절에 따라 `[4/7]`이 스킬 디렉터리를 역할별로 직접 링크하므로 이미 걸려 있음. 여기서 또 켜면 스킬 14개가 통째로 들어와 선별이 무의미해짐  |

배분 근거 실측은 [architect-review/6_caveman-ponytail-role-scoping.md](../architect-review/6_caveman-ponytail-role-scoping.md) 참조.


`claude plugin enable`은 부르지 않는다 — 유저 전역 `settings.json`을 고쳐 팀 밖 세션까지 건드리는데,
파인 활성화는 `--settings`가 이미 담당하므로 불필요하다.
