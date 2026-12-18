# My AI team

Claude Code와 Codex를 역할별로 선택해 tmux 패널에서 함께 실행하는 멀티에이전트 팀 환경입니다.
프로젝트마다 팀 구성·모델·역할 지침을 바꿀 수 있습니다.

## 빠른 시작

```bash
git clone https://github.com/khangte/my-ai-team.git ~/ai-setup
cd ~/ai-setup

# WSL / apt 기반 Linux
./install/wsl.sh /path/to/project    # 최초 1회 의존성 설치
./setup-team.sh /path/to/project    # 팀 실행

tmux attach -t team1               # 팀 세션 접속
```

- 사용하는 공급자 로그인 필요: Claude는 `/login`, Codex는 `codex login` (미로그인 시 실행 중 안내)
- 프로젝트 경로 생략 시: `$PROJECT_DIR` → 현재 디렉터리 순

### macOS

Homebrew 필요, Homebrew bash로 실행(기본 bash 3.2 미지원)

```bash
./install/mac.sh /path/to/project
"$(brew --prefix)/bin/bash" ./setup-team.sh /path/to/project
```

### 팀원과 같은 환경 공유 (Docker)

저장소의 `Dockerfile`로 `claude-team` 이미지를 빌드해, 팀원 모두 같은 OS·도구 구성에서 팀을 실행합니다. Claude Code·Codex는 빌드 시점의 최신 버전이 설치됩니다.

```bash
./install/docker.sh /path/to/project
docker exec -it claude-env-<프로젝트이름>-<경로체크섬> bash -lc "tmux attach -t team1"
```

### 기본 실행 옵션

  - `claude --dangerously-skip-permissions`
  - `codex --dangerously-bypass-approvals-and-sandbox`
  > 파일 수정·삭제에 승인을 받지 않음 → git 관리 프로젝트나 격리 환경에서 사용
  > 프로젝트의 `team/config.*.sh`는 설치 때 셸 코드로 실행됨 → 신뢰하는 프로젝트에서만 실행

## 팀 구성

![팀 구조](docs/diagrams/team-structure.png)

기본 팀 6인

| 역할 | 한글 표시 이름 | 담당 |
| --- | --- | --- |
| team-lead | 팀장 | 작업 배분·결과 수합·사용자 대화·git 커밋 |
| architect | 기획 | 스펙·설계·구현 계획, 기술 조사, 완료조건 판정·설계 이탈 승인 |
| uiux-designer | UI/UX | UX·레퍼런스 조사, UI/UX 명세, 구현 화면 검수 |
| frontend-developer | 프론트엔드 | 프론트엔드 구현·API 연동·반응형·브라우저 검증 |
| backend-developer | 백엔드 | 백엔드 구현·API·DB·테스트·빌드 |
| code-reviewer | 리뷰어 | 코드 리뷰·QA·커버리지 판정 |

- 작업 흐름: (architect 계획) → uiux-designer 명세 → frontend-developer 구현 → uiux-designer 화면 검수 → code-reviewer 리뷰 → team-lead 커밋
- UI/UX 설계가 필요 없으면 `team/members.conf`에서 uiux-designer 제외
- 사용자 대화·커밋은 0번 파인(첫 행 역할)만 한다. 나머지 파인은 PATH 앞의 `bin/guard/git`이 `commit`·`merge`·`rebase`·`cherry-pick`·`revert`·`am`·`pull`·`commit-tree`를 막는다

### 프로젝트별 설정

기존 프로젝트에서 자체 `team/members.conf`, 역할 파일, 스킬 배분표를 쓰는 경우 위 표의 역할 ID에 맞춰 이름을 바꾼 뒤 팀을 다시 설정합니다. `team-lead`는 첫 행에 둡니다.

- 대상 프로젝트에 `team/members.conf`가 있으면 저장소 기본값 대신 그 파일만 사용
- 저장소의 [team/members.conf](team/members.conf)를 복사해 수정
- 역할 줄을 추가·삭제해 팀원 구성 조정 (예: 작은 수정은 team-lead·backend-developer·code-reviewer 3인)
- 작업 유형별 예시(작은 수정·읽기 전용 조사·설계·리뷰)와 선택 기준: [팀 구성 선택](docs/guides/team-composition.md)
- 파싱 로직은 `lib/setup-common.sh`에 있어 로직 변경 시 재복사 불필요

```text
# /path/to/project/team/members.conf
# tmux 세션 이름
SESSION=team1
# 팀원 정의
team-lead|claude-sonnet-5-5|medium
architect|claude-sonnet-5-5|high
uiux-designer|gpt-6.1-terra|medium
frontend-developer|gpt-6.1-terra|medium
backend-developer|claude-sonnet-5-5|medium
code-reviewer|gpt-6.1-sol|medium
```

- 형식: `role|model|effort`, 줄 순서 = 패널 배치 순서
- 필수: `SESSION`, `role`, `model` (비었거나 형식 오류 시 경고 후 중단)
- `model`: 전체 모델 ID, 접두사로 공급자 결정 (`claude-*` Claude, `gpt-*` Codex)
- `effort`: `low`·`medium`·`high`·`xhigh`·`max` 중 모델 지원 값. 비우면 CLI 기본값(테두리에 `effort 비어 있음` 표시)
- 설치 스크립트도 같은 구성을 읽어 필요한 CLI만 설치

### 지침과 스킬

| 설정 파일 | 적용 방식 |
| --- | --- |
| `team/common/CLAUDE.md` | 대상 프로젝트 루트의 `CLAUDE.md`에 마커 블록으로 병합(심볼릭 링크면 실제 파일에 병합, 이미 있는 `@import` 줄은 중복하지 않음) |
| `team/common/AGENTS.md` | 커스터마이즈 가능한 팀 지침 원본. 대상 프로젝트 `AGENTS.md`에는 내용 대신 이 파일 경로를 가리키는 한 줄만 마커 블록으로 기록(재실행해도 한 번). 프로젝트에 `team/common/AGENTS.md`가 있으면 그 사본을, 없으면 ai-setup 원본을 가리킴 |
| `team/roles/{역할}.md` | 프로젝트 `team/roles/` → 프로젝트 `team/{역할}.md`(예전 위치) → 저장소 기본 지침 순으로 사용 |
| `lib/team-core.md` | 모든 역할 지침에 항상 붙는 팀 공통 규칙·통신 규칙. `team/` 밖이라 저장소 원본만 읽으며 프로젝트가 덮어쓸 수 없음 |
| `team/common.md` (프로젝트) | 더 이상 읽지 않음. 있으면 setup이 무시 경고를 내며, 프로젝트 지침은 `team/common/AGENTS.md`에 둔다 |
| `team/config.claude.sh`·`team/config.codex.sh` | 역할별 스킬·플러그인 배분. 프로젝트 파일이 있으면 기본 배분표를 통째로 대체 |

- 역할 지침 전달: Claude는 `--append-system-prompt-file`, Codex는 `.team/{역할}/AGENTS.md` 생성
- 새 역할 추가 시 `team/roles/{역할}.md` 작성, 배분표에 스킬 배정
- 상세: [스킬·플러그인 가이드](docs/guides/skill-allocation.md)

### 서브에이전트

파인으로 상주할 필요 없는 작업은 서브에이전트에 맡깁니다. setup은 팀에 있는 공급자에 맞춰 `.claude/agents/`와 `.codex/agents/`의 정의를 대상 프로젝트로 복사합니다. 프로젝트에서 직접 만들거나 수정한 정의는 보존합니다.

| 에이전트 | 모델 | 역할 |
| --- | --- | --- |
| `researcher` | sonnet (Claude), gpt-6.1-terra (Codex) | 코드·git 이력·웹·공식 문서·논문을 조사하고 같은 형식으로 출처와 미확인 항목을 보고. architect와 doc-verifier는 현재 파인의 정의를 직접 호출 |
| `test-engineer` | haiku | 테스트·빌드·린트·타입 검사 실행, 또는 호출자가 정한 케이스 표와 기준 테스트로 반복 테스트를 작성하고 실행 결과를 보고 |
| `web-qa` | sonnet | frontend-developer의 화면 동작·접근성 검증과 스크린샷 수집 |
| `design-qa` | gpt-6.1-terra | (Codex) uiux-designer가 호출. frontend-developer 증거를 명세와 대조하고 빠진 항목만 브라우저에서 확인 |

- `.claude/agents/`의 정의는 Claude 파인이 `Agent` 도구로, `.codex/agents/`의 정의(`*.toml`)는 Codex 파인이 서브에이전트 요청으로 호출합니다. 서로의 정의는 쓸 수 없어, 필요하면 `say team-lead`로 요청합니다.
- 단순 코드 탐색은 `caveman:cavecrew-investigator`(team-lead·tech-writer 한정)를 씁니다.

## 운영

### 세션 관리

```bash
tmux attach -t team1                          # 접속
tmux capture-pane -t team1:0.2 -p | tail -5    # 특정 패널 진행 확인
tmux kill-session -t team1                    # 종료
```

- `setup-team.sh` 재실행 시 같은 이름의 기존 세션을 종료하고 새로 구성

### 진단과 상태

저장소 루트에서 실행. 다른 프로젝트는 끝에 경로 추가.

```bash
./bin/team doctor            # 팀 구성·필수 도구·공급자 인증 점검 (실행 중이면 파인 상태 포함)
./bin/team status            # 역할별 모델·기동 상태·대기 메시지 수/지연·최근 전달 수신 상태·시작 훅 관측 여부
./bin/team status --watch    # 2초마다 갱신, Ctrl+C로 종료
./bin/team failures          # 전송 실패로 큐에서 빠진 메시지 목록(이유·재제출 여부)
./bin/team retry <실패_ID>    # 실패 메시지 재제출
./bin/team restart-role <역할> [모델] [경로]   # 그 역할 파인만 재기동(세션·다른 파인 유지)
```

- 팀 파인 안에서는 `team`이 PATH에 등록됨
- 같은 실패 ID는 한 번만 재제출된다. 다시 `retry`하면 거절하고 앞서 만든 새 요청 ID를 보여 준다. 재제출이 실패하면 다시 시도할 수 있다
- 수신 상태(`제출 추정`·`수신 확인`·`수신 미확인`)는 역할마다 마지막 전달 한 건 기준이다. 정의: [패널 메시징 가이드](docs/guides/pane-messaging.md#수신-상태)
- `restart-role`에 모델(`claude-*`·`gpt-*`)을 주면 프로젝트 `team/members.conf`의 그 역할 줄 모델만 바꾸고 새 공급자로 재기동한다(예: Codex 한도 시 Claude로 전환). 프로젝트 파일이 없으면 거부하고, 재기동이 실패하면 원래 모델로 되돌린다. 자기 파인은 재기동할 수 없다

### 패널 간 메시지

```bash
say team-lead "[backend-developer] Implementation complete."
say :0.0 "[backend-developer] Tests passed."
SAY_NOWAIT=1 say backend-developer "Stop the current task."   # 작업 중단
./bin/say team1:0.0 "..."                          # 팀 밖 셸에서
```

- 상대가 작업 중이면 큐에 쌓였다가 유휴 시 전달
- 보고 규칙·장애 대응: [패널 메시징 가이드](docs/guides/pane-messaging.md)

### 로그

- 프롬프트·툴 사용 기록: 대상 프로젝트 `.team-logs/{역할}.jsonl` (Claude·Codex 공통 형식, 자체 `.gitignore`로 커밋 제외)
- 런타임 생성 파일(지침·스킬 링크 등): `.team/`

## 프로젝트 구조

```text
ai-setup/
├── setup-team.sh        # 팀 실행 진입점: tmux 세션·패널 구성, 지침·스킬 배치
├── bin/                 # 팀 패널 PATH에 등록되는 실행 파일
│   ├── team             # doctor·status·failures·retry
│   ├── say              # 패널 간 메시지 전송·큐
│   ├── log-hook         # 프롬프트·툴 사용 로그 기록 훅
│   └── guard/git        # 0번 외 파인의 커밋 계열 git 명령 차단
├── lib/                 # 설치·실행 스크립트 공용 모듈 (members.conf 파싱, 전송 실패 기록)
├── install/             # 환경별 의존성 설치 (wsl·mac·docker)
├── team/                # 기본 팀 구성·역할 지침·스킬 배분표 (roles/: 역할 지침, common/: 대상 프로젝트 루트에 병합되는 파일)
├── .claude/agents/      # Claude 서브에이전트 정의 (setup이 대상 프로젝트로 복사)
├── .codex/agents/       # Codex 서브에이전트 정의 (design-qa.toml, researcher.toml)
├── CLAUDE.md·AGENTS.md  # 이 저장소 자체 지침 (AGENTS.md는 team/common/AGENTS.md를 가리키는 한 줄)
├── Dockerfile
├── tests/
└── docs/                # 가이드·설계 계획·리뷰 판정
```

## 참고 문서

- [패널 메시징과 장애 대응](docs/guides/pane-messaging.md)
- [토큰 비용과 절감 근거](docs/guides/token-cost.md)
- [역할별 스킬·플러그인 배분](docs/guides/skill-allocation.md)
- [기능별 설계·구현 계획](docs/plans/)
- [설계 리뷰 판정](docs/architect-review/)
