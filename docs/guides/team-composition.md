# 작업 유형별 팀 구성 선택

작업 유형에 맞는 역할 구성을 [team/examples/](../../team/examples/)의 예시에서 골라 프로젝트의 `team/members.conf`로 쓴다. 로더와 프로젝트 우선 규칙은 기존 그대로다. [공유 로더](../../lib/setup-common.sh), [프로젝트별 설정](../../README.md#프로젝트별-설정)

- 예시는 이후 새로 구성하는 프로젝트에 적용한다. 실행 중인 팀의 세션·파인·큐와 기존 프로젝트의 설정 파일은 바꾸지 않는다.
- 효과(속도·비용·품질)는 아직 검증되지 않았다. 현재 근거는 고정 4역할 9건의 탐색 기준선뿐이다. 개선 여부는 아래 [한 요인 비교](#한-요인-비교-계획)로 판단한다.

## 예시 선택

| 예시 | 파인 순서 | 고를 때 | 고르지 않을 때 |
| --- | --- | --- | --- |
| [small-change](../../team/examples/small-change.conf) | `team-lead → backend-developer → code-reviewer` | phase 계획이 아닌, 설계 변경이 없는 백엔드 수정. 작성자(backend-developer)와 독립 리뷰어(code-reviewer)가 나뉜다. | phase 계획 작업(`docs/superpowers/plans/` 경로가 붙은 지시), 구조 변경·스펙 해석이 필요하면 planned-change. 화면 변경이 있으면 아래 화면 검수 행. |
| [read-only](../../team/examples/read-only.conf) | `team-lead → backend-developer` | 조사와 결과 수합. 설계·구현·승인 게이트가 없는 일. Claude만 필요하다. | 코드 수정, 코드 승인, 설계 판단이 하나라도 있으면 쓰지 않는다. 전문 조사·설계 판단은 architect가 있는 구성. |
| [planned-change](../../team/examples/planned-change.conf) | `team-lead → architect → backend-developer → code-reviewer` | 설계 판단과 독립 리뷰가 있는 백엔드 작업. 구성 비교의 4역할 기준이다. | — |
| [interview-prep](../../team/examples/interview-prep.conf) | `team-lead → tech-writer`(+`researcher` 서브에이전트) → `doc-verifier` | 지난 프로젝트의 면접 예상 질문·답변 작성. tech-writer가 포트폴리오에서 질문을 설계하고, researcher 서브에이전트가 추가 학습 자료와 질문에 쓰이는 프로젝트 주장을 범주 단위로 원본에서 확인한다. doc-verifier가 답변과 출처를 독립적으로 검토한다. | 대상 저장소의 코드를 바꾸는 일. 구성 비교 대상이 아니다. |
| 화면 검수 (예시 없음) | 저장소 [team/members.conf](../../team/members.conf)의 `uiux-designer`·`frontend-developer` 행을 살린 구성 | UI/UX·frontend-developer 변경. 화면 작업은 uiux-designer 검수와 code-reviewer 리뷰 흐름을 그대로 따른다. | 이번 예시들은 화면 역할이 없으므로 화면 변경에 쓰지 않는다. |

| 역할 | 개발 예시의 모델 | 추론 강도 |
| --- | --- | --- |
| `team-lead` | `claude-sonnet-5-5` | `high` |
| `architect` | `gpt-6.2-sol` | `high` |
| `backend-developer` | `claude-opus-5-5` | `medium` |
| `code-reviewer` | `gpt-6.2-sol` | `medium` |

- interview-prep은 `team-lead`에 `claude-sonnet-5-5`·`high`, `tech-writer`에 `claude-opus-5-5`·`high`, `doc-verifier`에 `gpt-6.2-sol`·`medium`을 쓴다. `tech-writer`와 `doc-verifier`는 필요할 때 각 공급자의 `researcher`를 직접 호출한다.
- 모델은 실측과 기준 커밋 설정에서 가져왔다. 계정의 모델 접근 권한과 현재 요금은 확인하지 않았다.
- 역할 지침과 스킬·플러그인 배분은 프로젝트가 쓰던 방식(`team/<role>.md`, `team/config.*.sh`)을 그대로 따른다.

### 역할 인계

- **small-change**: architect가 없다. 역할 지침에는 architect로 가는 경로가 남아 있어, 이 구성에서 `say architect`는 알 수 없는 역할로 실패한다.
  - backend-developer의 phase 완료 보고와 설계 이탈 판단, code-reviewer의 설계 판단 지적·설계 이탈 보고가 그 경로다. [backend-developer 완료 보고](../../team/roles/backend-developer.md#작업-완료-후), [code-reviewer 보고 경로](../../team/roles/code-reviewer.md)
  - 그래서 phase 계획 작업에는 쓰지 않는다.
  - team-lead는 배정 지시에 backend-developer·code-reviewer 모두를 위한 중단 경로를 적는다: "설계 판단이 필요해지면 작업을 멈추고 `say team-lead`로 보고한다(architect 없음)." team-lead는 그 보고를 받으면 planned-change 구성으로 다시 배정한다.
  - 코드 품질 지적은 code-reviewer → backend-developer 직행 그대로이고, 커밋 게이트는 team-lead가 맡는다. [커밋 게이트](../../team/roles/team-lead.md#커밋-게이트)
- **read-only**: code-reviewer가 없으므로 결과물은 조사 보고서뿐이다. backend-developer는 조사 결과를 team-lead에 보고하고, 코드를 바꾸지 않는다. 조사 중 수정이나 설계 판단이 필요해지면 구성을 바꿔 다시 배정한다.
- **0번 파인 = team-lead (필수)**: `members.conf`의 첫 행은 반드시 `team-lead`이고 `team-lead`는 다른 행에 둘 수 없다. 어기면 `setup-team.sh`가 기동을 거부한다. `say team-lead`, 차단 보고, 자동 종료 신호가 0번 파인으로 간다.
  - 사용자와 대화하고 커밋하는 것은 0번 파인뿐이다. 다른 파인은 PATH 앞의 `bin/guard/git`이 `commit`·`merge`·`rebase`·`cherry-pick`·`revert`·`am`·`pull`·`commit-tree`를 막는다.
- **공통 지침**: `lib/team-core.md`(공통 규칙·통신)는 모든 역할 지침 뒤에 항상 붙고 프로젝트가 덮어쓸 수 없다. 커스터마이즈 지침은 `team/common/AGENTS.md`에 두며, 대상 프로젝트 `AGENTS.md`에는 그 경로를 가리키는 한 줄만 기록된다(프로젝트의 `team/common/AGENTS.md`가 있으면 그 사본을 가리킴). 프로젝트의 `team/common.md`는 읽지 않고 무시 경고를 낸다. 수정은 파인 재기동 후 반영된다.
- **interview-prep**: team-lead가 사용자와 대화하며 입력을 받아 tech-writer에 배분하고 커밋한다. tech-writer 지침은 `team/roles/tech-writer.md`를 그대로 쓴다.
  - 두 `researcher`는 같은 형식으로 조사 결과와 출처를 회신한다. `doc-verifier`는 판정에 쓰는 원본을 직접 확인한다. 면접 산출물은 `docs/interview/` 아래에 둔다. [Claude researcher](../../.claude/agents/researcher.md), [Codex researcher](../../.codex/agents/researcher.toml), [doc-verifier](../../team/roles/doc-verifier.md)
  - 스킬 배분은 역할 이름을 따르므로 tech-writer는 `config.*.sh`의 `tech-writer` 키를 받는다.
- **planned-change**: 기준선을 측정한 4역할 흐름과 같다. 저장소 기본 `team/members.conf`는 uiux-designer·frontend-developer를 포함한 6역할이다. [업무 처리 흐름](../../team/roles/team-lead.md#업무-처리-흐름)

### 세션 이름

- 예시의 `SESSION=team-example-*`는 자리표시자다. 서로 다른 프로젝트가 같은 예시를 그대로 쓰면 세션 이름이 겹친다.
- 프로젝트마다 고유한 `SESSION`을 정한다(예: `myapi-small`).
- `setup-team.sh`의 보호 범위에는 한계가 있다.
  - 거부하는 경우: 같은 이름의 세션에 다른 프로젝트의 `@project` 표시가 있을 때뿐이다.
  - 종료하는 경우: `@project`가 없는 같은 이름 세션(직접 만든 세션 등)은 기존 세션으로 보고 `kill-session`한다.
  - 대상 지정이 `-t "$SESSION"`이라 정확한 이름이 아닌 접두사로도 맞을 수 있다.
- 따라서 기동 전에 실제로 쓸 tmux 소켓에서 `setup-team.sh`와 같은 대상 지정으로 확인한다. 0이면 정확한 이름이든 접두사로 맞는 다른 세션(예: `myapi-small-other`)이든 종료 대상이 있다는 뜻이므로 기동하지 않는다. 종료 코드 1일 때만 기동한다.

```bash
if tmux has-session -t "myapi-small" 2>/dev/null; then   # setup-team.sh와 같은 비정확 대상
    echo "맞는 세션이 있음 — 기동하지 말고 SESSION을 바꾼다"
    tmux list-sessions -F '#{session_name}'               # 어느 세션이 맞았는지 확인
fi
# 기본이 아닌 소켓을 쓰면 같은 옵션을 붙인다: tmux -L <이름> … 또는 tmux -S <경로> …
```

## 적용 절차

### 새 프로젝트

임시 프로젝트에서 먼저 해석 결과를 확인한다. 설치·기동을 호출하지 않는다.

```bash
proj="$(mktemp -d)"; mkdir -p "$proj/team"
# 고유 세션명으로 바꿔 새 파일에 쓴다(sed -i는 GNU·macOS 문법이 달라 쓰지 않는다).
sed 's/^SESSION=.*/SESSION=myapi-small/' team/examples/small-change.conf > "$proj/team/members.conf"
SCRIPT_DIR="$PWD" PROJECT_ARG="$proj" bash -c 'source lib/setup-common.sh && setup_load_team &&
  echo "$SESSION | ${MEMBER_NAMES[*]} | ${MEMBER_AGENTS[*]} | claude=$NEED_CLAUDE codex=$NEED_CODEX"'
# → myapi-small | team-lead backend-developer code-reviewer | claude claude codex | claude=true codex=true
```

- 결과가 맞으면 같은 파일을 실제 새 프로젝트의 `team/members.conf`로 둔다.
- `NEED_CODEX=false`인 구성(read-only)은 Codex 설치·인증이 필요 없다.

### 설정이 이미 있는 프로젝트

- 덮어쓰지 않는다. 바꿀 후보를 차이로 먼저 보여 준다: `diff -u <프로젝트>/team/members.conf team/examples/<예시>.conf`
- 실제 적용은 team-lead 절차를 거친다. 실행 중인 팀이 있으면 다음 기동부터 반영된다.

## 한 요인 비교 계획

이후 실모델 비교는 사용자 승인을 먼저 받는다. 한 번의 비교에서는 한 가지 요인만 바꾼다. [비교 기준](../multi-agent-orchestration-proposal.md#비교-실험과-채택-판단)

| 비교 | 짝 | 바꾸는 것 | 고정하는 것 |
| --- | --- | --- | --- |
| 구성 (수정) | planned-change ↔ small-change | 역할 수(architect 유무) | 공통 세 역할의 모델·강도, 입력, 완료조건 |
| 구성 (조사) | planned-change ↔ read-only | 역할 수(architect·code-reviewer 유무) | 공통 두 역할의 모델·강도, 입력, 완료조건 |
| 모델 | small-change ↔ 사본 | `backend-developer|claude-opus-5-5|medium` → `backend-developer|claude-sonnet-5-5|medium` 한 줄 | 역할 순서, 공급자, 강도, team-lead·code-reviewer 모델 |

- 양쪽에서 기준 커밋, 스킬·플러그인, 승인 방식, CLI·모델 버전, cold/warm 준비 상태를 맞추고 실행 순서를 교차한다.
- 오프라인 테스트가 위 짝마다 한 요인만 다름을 확인한다: `bash tests/team_profiles_test.sh`
- 승인 요청에는 대상 비교, 유형별 표본 수, 비용·시간 상한을 적는다. 표본 수와 예상 비용은 승인 범위 안에서 정한다.

### 보고 양식

| 항목 | 내용 |
| --- | --- |
| 지연 | 유형·구성별 중앙 완료 시간과 분포. P95는 표본이 적으면 탐색값으로 표시한다. |
| 성공률 | 성공·실패·시간 초과 건수 |
| 검수 | 독립 리뷰·UI 검수를 거쳤는지, 승인이 확인됐는지(미확인 구분) |
| 전달 | 요청 수 대비 수신·유실 확인·미확인 |
| 토큰 | 공급자별로 따로, 관측/분모(턴)를 함께 적는다. 공급자 간 합산하지 않는다. |

- 잠정 채택 기준: 중앙 완료 시간 또는 완료 건당 토큰 15% 이상 개선, 다른 비교 가능 지표의 악화 5% 이내, 기존 검수 통과.
- 토큰 관측이 불충분하면 판단 범위를 시간·품질로 한정하고 비용 우위는 미확인으로 둔다.

## 현재 기준선의 한계

- 9건 모두 고정 4역할 구성이었다. read_only 3건은 수합됐다. small_change는 1건 승인 미확인, 2건은 측정 도구의 유휴 판정 문제로 시간 초과였다. design_review 3건은 승인 미확인이다.
- 사용량 관측은 Codex 25/25턴, Claude 0/51턴이다. Claude 쪽 비용은 비교할 수 없다.
- 플러그인 설치를 끈 격리 환경이었다. 유형당 3건이라 P95는 탐색값이다.
- 따라서 이 예시들은 사례별 후보이고, 효과 판정은 위 통제 비교 뒤에 한다.
