# AI Agent Orchestration

Claude Code와 Codex의 작업 배분, 구현, 검증, 커밋을 하나의 흐름으로 잇는 에이전트 오케스트레이션 환경입니다.
만드는 모델과 검증하는 모델을 분리하려고 파인을 두 개 씁니다. Claude가 만들고, 구현에 참여하지 않은 Codex가 검증합니다.

- **조율과 구현**: Claude `claude`가 요청을 받아 직접 고치거나 역할별 서브에이전트에 배분하고, 결과를 통합해 커밋합니다.
- **독립 검증**: Codex `codex`가 코드 변경을 검증하고 UI 명세를 씁니다. 리뷰에서 남은 작은 지적은 직접 고쳐 커밋합니다.
- **실행 방식**: 두 에이전트는 tmux 패널에서 나란히 실행되며 `say` 메시지로 지시와 결과를 주고받습니다.

## 빠른 시작

```bash
git clone https://github.com/khangte/my-ai-team.git ~/ai-setup
cd ~/ai-setup

# WSL / apt 기반 Linux
./install/wsl.sh /path/to/project    # 최초 1회 의존성 설치
./setup-team.sh /path/to/project    # 팀 실행

tmux attach -t team1              # 팀 세션 접속
```

- Claude와 Codex 로그인이 모두 필요: Claude는 `/login`, Codex는 `codex login` (미로그인 시 실행 중 안내)
- 기본 구성은 [team/members.conf](team/members.conf)의 두 파인. 바꾸려면 [프로젝트별 설정](#프로젝트별-설정)

> [!WARNING]
> 팀 파인은 승인 없이 실행됩니다(`claude --dangerously-skip-permissions`, `codex --dangerously-bypass-approvals-and-sandbox`). 파일 수정, 삭제에 승인을 받지 않으므로 git 관리 프로젝트나 격리 환경에서 사용하세요.
> 프로젝트의 `team/config.*.sh`는 설치 때 셸 코드로 실행됩니다. 신뢰하는 프로젝트에서만 실행하세요.

### macOS

```bash
./install/mac.sh /path/to/project
"$(brew --prefix)/bin/bash" ./setup-team.sh /path/to/project
```

### 팀원과 같은 환경 공유 (Docker)

저장소의 `Dockerfile`로 `claude-team` 이미지를 빌드해, 팀원 모두 같은 OS, 도구 구성에서 팀을 실행합니다. Claude Code/Codex는 빌드 시점의 최신 버전이 설치됩니다.

```bash
./install/docker.sh /path/to/project
docker exec -it claude-env-<프로젝트이름>-<경로체크섬> bash -lc "tmux attach -t team1"
```

## 오케스트레이션 구조

![팀 구조](docs/diagrams/team-structure.png)

| 파인 | 역할 | 모델 | 담당 |
| --- | --- | --- | --- |
| 0 | claude | claude-sonnet-5-6 (Claude) | 사용자 대화, 작업 배분, 영향이 제한적인 저위험 수정, 결과 통합, git 커밋 |
| 1 | codex | gpt-6.2-sol (Codex) | 코드 리뷰, Design QA, 승인 기록, UI 명세 작성과 커밋, 리뷰의 작은 지적 수정과 커밋 |

- 작업 흐름: 0번 파인(Claude)이 직접 수정하거나 자식에게 배분 → 테스트 → codex 검증 → claude 커밋 (리뷰에서 남은 작은 지적은 codex가 고쳐 직접 커밋)
- UI 작업 흐름: 1번 파인(Codex)의 `ui-designer` 명세와 커밋 → `frontend` 구현 → `web-qa` 화면 증거 → 1번 파인(Codex)이 `design-qa`로 화면 검수 후 코드 리뷰. 기존 화면 한 파일의 국소적인 저위험 문구나 스타일 수정은 `claude`가 직접 고치고 화면 확인 후 코드 리뷰를 받습니다. 의미가 그대로인 오탈자만 고치면 `trivial`로 검사 결과를 기록하고 리뷰를 생략합니다.
- 직접 수정 조건, 반려와 보류 규칙: [두 파인 팀](docs/guides/team.md)
- 두 파인 모두 프로젝트 루트에서 실행하며, `.team/`에는 실행 상태(런타임 파일, Codex 격리 홈)만 둔다

### 서브에이전트

파인 없이 호출될 때만 실행합니다. setup은 `.claude/agents/`, `.codex/agents/`의 정의를 대상 프로젝트로 복사합니다.

| 호출자 | 에이전트 | 모델 | 역할 |
| --- | --- | --- | --- |
| claude | `architect` | opus | 계획, 완료조건 대조 |
| claude | `backend` | sonnet | 서버, API 구현 |
| claude | `frontend` | sonnet | 프론트엔드 구현, 반려 수정 |
| claude | `test-engineer` | haiku | 테스트, 빌드, 린트, 타입 검사 실행과 반복 테스트 작성 |
| claude | `web-qa` | sonnet | 화면 동작, 접근성 검증과 스크린샷 수집 |
| claude, codex | `researcher` | sonnet (Claude), gpt-6.1-terra (Codex) | 코드, git 이력, 웹, 공식 문서, 논문 조사 |
| codex | `ui-designer` | gpt-6.3-astra | UI/UX 명세 작성(커밋은 부모 1번 파인) |
| codex | `design-qa` | gpt-6.3-astra | 실제 화면과 명세 대조 |

- Claude 파인과 Codex 파인은 서로의 서브에이전트 정의를 쓸 수 없습니다.
- 자식의 `say`, `tmux`, `git commit/push`, `snapshot` 기록은 [bin/child-guard](bin/child-guard)가 거부합니다.

## 설정

### 프로젝트별 설정

- 대상 프로젝트에 `team/members.conf`가 있으면 저장소 기본값 대신 그 파일만 사용
- 저장소의 [team/members.conf](team/members.conf)를 복사해 수정

```text
# /path/to/project/team/members.conf
# tmux 세션 이름
SESSION=team1
# model|effort — 첫 줄 0번 파인(Claude), 둘째 줄 1번 파인(Codex)
claude-sonnet-5-6|high
gpt-6.2-sol|medium
```

- 형식: `model|effort`. 첫 줄은 `claude-*`, 둘째 줄은 `gpt-*` 모델만 허용 (다르면 기동 전 거부)
- 필수: `SESSION`, `model` (비었거나 형식 오류 시 경고 후 중단). 옛 `role|model|effort` 형식은 거부
- `model`: 전체 모델 ID
- `effort`: `low`/`medium`/`high`/`xhigh`/`max` 중 모델 지원 값. 비우면 CLI 기본값(테두리에 `effort 비어 있음` 표시)

### 지침과 스킬

| 설정 파일 | 적용 방식 |
| --- | --- |
| `team/prompts/common.md` | 두 파인이 함께 지키는 규칙과 메시지 형식. 아래 두 지침 앞에 붙는다 |
| `team/prompts/CLAUDE.md` | 0번 파인 전용 지침. 기동할 때 `--append-system-prompt-file`로 주입 |
| `team/prompts/AGENTS.md` | 1번 파인 전용 지침. 기동할 때 격리 홈의 `AGENTS.md`(`.team/codex/.codex-home/`)로 주입 |
| `team/config.claude.sh`/`team/config.codex.sh` | 설치할 플러그인 목록과 gstack 스킬 목록. 프로젝트 파일이 있으면 기본 목록을 통째로 대체 |

- 지침은 팀 파인에만 주입하고 프로젝트의 `CLAUDE.md`, `AGENTS.md`에는 쓰지 않는다. 예전 setup이 병합한 마커 블록은 다음 실행 때 지운다
- 지침을 바꾸려면 대상 프로젝트에 같은 이름의 `team/prompts/*.md`를 둔다. 있는 파일만 저장소 원본을 대신한다
- Claude 플러그인은 목록 전체를 이 프로젝트에만 설치한다(`claude plugin install <플러그인> --scope local`). 이 프로젝트 local 범위에 이미 설치, 활성화돼 있으면 "이미 설치됨"만 출력
- Codex 플러그인은 `codex`의 격리 `CODEX_HOME`(`.team/codex/.codex-home`)에 설치한다. 이미 있으면 "이미 설치됨"만 출력
- gstack은 플러그인이 아니라 스킬만 쓴다. Claude 스킬은 프로젝트 `.claude/skills/`에 링크하고 `.git/info/exclude`에 올린다. 같은 이름의 사용자 파일은 덮어쓰지 않는다

## 운영

### 세션 관리

```bash
tmux attach -t team1                          # 접속
tmux capture-pane -t team1:0.1 -p | tail -5    # 특정 패널 진행 확인
tmux kill-session -t team1                    # 종료
```

- `setup-team.sh` 재실행 시 같은 이름의 기존 세션을 종료하고 새로 구성

### 진단과 상태

저장소 루트에서 실행하며, 다른 프로젝트는 끝에 경로를 추가합니다.

| 명령 | 용도 |
| --- | --- |
| `./bin/team doctor` | 팀 구성, 필수 도구, 공급자 인증 점검 |
| `./bin/team status [--watch]` | 역할별 모델, 기동 상태, 대기 메시지, 최근 수신 상태 (`--watch`는 2초마다 갱신) |
| `./bin/team failures` | 전송 실패로 큐에서 빠진 메시지 목록 |
| `./bin/team retry <실패_ID>` | 실패 메시지 재제출 |
| `./bin/team restart-role <claude\|codex> [모델] [경로]` | 그 파인만 재기동(세션, 다른 파인 유지) |
| `./bin/team usage <Task_ID>` | Task 구간의 Claude, Codex 사용량을 부모와 자식으로 나눠 표시, `start --budget` 대비 경고 |

- 승인 기록(`snapshot`)은 파인이 팀 흐름에 따라 직접 쓴다: [승인 스냅샷](docs/guides/approval-snapshot.md)

### 패널 간 메시지

```bash
say claude "[codex] Review complete."
say :0.0 "[codex] Tests passed."
SAY_NOWAIT=1 say codex "Stop the current task."   # 작업 중단
./bin/say team1:0.0 "..."                          # 팀 밖 셸에서
```

- 상대가 작업 중이면 큐에 쌓였다가 유휴 시 전달
- 보고 규칙, 장애 대응: [패널 메시징 가이드](docs/guides/pane-messaging.md)

### 로그

- 프롬프트, 툴 사용 기록: 대상 프로젝트 `.team-logs/{역할}.jsonl` (Claude/Codex 공통 형식, 자체 `.gitignore`로 커밋 제외)
- 런타임 생성 파일(지침, 설정, Claude 세션 ID 기록, Codex 격리 홈): `.team/`

## 프로젝트 구조

```text
ai-setup/
├── setup-team.sh        # 팀 실행 진입점: tmux 세션, 패널 구성, 지침, 플러그인, 스킬 설치
├── bin/                 # 팀 패널 PATH에 등록되는 실행 파일
│   ├── team             # doctor/status/failures/retry/restart-role/usage
│   ├── say              # 패널 간 메시지 전송, 큐
│   ├── child-guard      # 자식 에이전트의 say, 커밋, 승인 기록 차단
│   ├── snapshot         # 검증 판정을 변경본에 결속
│   ├── stop-children    # Stop 훅 보조: 작업 중인 셸 자식이 있는지 판정
│   ├── log-hook         # 프롬프트, 툴 사용 로그 기록 훅
│   └── guard/git        # 0번 외 파인의 커밋 계열 git 명령 차단 (1번 파인은 commit만 허용)
├── lib/                 # 설치, 실행 스크립트 공용 모듈 (members.conf 파싱, 전송 실패 기록)
├── install/             # 환경별 의존성 설치 (wsl/mac/docker)
├── team/                # 기본 팀 구성, 역할 지침, 플러그인, 스킬 목록 (prompts/: 파인을 띄울 때 주입하는 지침)
├── .claude/agents/      # Claude 서브에이전트 정의 (setup이 대상 프로젝트로 복사)
├── .codex/agents/       # Codex 서브에이전트 정의 (researcher.toml, design-qa.toml, ui-designer.toml)
└── docs/                # 가이드(guides/), 팀 구조 그림(diagrams/)
```
