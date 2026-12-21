# My AI team

Claude Code와 Codex를 tmux 패널 2개에서 함께 실행하는 멀티에이전트 팀 환경입니다.
Claude `team-lead`가 설계와 구현을 자식 에이전트로 처리하고, Codex `code-reviewer`가 모든 코드 변경을 독립 검증합니다.

## 빠른 시작

```bash
git clone https://github.com/khangte/my-ai-team.git ~/ai-setup
cd ~/ai-setup

# WSL / apt 기반 Linux
./install/wsl.sh /path/to/project    # 최초 1회 의존성 설치
./setup-team.sh /path/to/project    # 팀 실행

tmux attach -t team2              # 팀 세션 접속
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
docker exec -it claude-env-<프로젝트이름>-<경로체크섬> bash -lc "tmux attach -t team2"
```

## 팀 구성

![팀 구조](docs/diagrams/team-structure.png)

| 파인 | 역할 | 모델 | 담당 |
| --- | --- | --- | --- |
| 0 | team-lead | claude-sonnet-5-5 (Claude) | 작업 배분, 작은 단일 파일 수정, 결과 통합, 사용자 대화, git 커밋 |
| 1 | code-reviewer | gpt-6.2-sol (Codex) | 코드 리뷰, Design QA, 승인 기록 |

- 작업 흐름: team-lead가 직접 수정하거나 자식에게 배분 → 테스트 → code-reviewer 검증 → team-lead 커밋
- UI 작업 흐름: `hybrid-ui-designer` 명세 → `hybrid-frontend` 구현 → `web-qa` 화면 증거 → code-reviewer가 `hybrid-design-qa`로 화면 검수 후 코드 리뷰
- 직접 수정 조건, 반려와 보류 규칙: [하이브리드 팀](docs/guides/hybrid-team.md)
- 프로젝트 `members.conf`에서 `MODE`를 빼고 역할 줄을 늘리면 6인 팀으로 실행 [팀 구성 선택](docs/guides/team-composition.md)

### 서브에이전트

파인 없이 호출될 때만 실행합니다. setup은 `.claude/agents/`, `.codex/agents/`, `team/hybrid/agents/`의 정의를 대상 프로젝트로 복사합니다.

| 호출자 | 에이전트 | 모델 | 역할 |
| --- | --- | --- | --- |
| team-lead | `hybrid-architect` | 부모 모델 상속 | 계획, 완료조건 대조 |
| team-lead | `hybrid-backend` | 부모 모델 상속 | 서버, API 구현 |
| team-lead | `hybrid-frontend` | claude-sonnet-5-5 | 프론트엔드 구현, 반려 수정 |
| team-lead | `hybrid-ui-designer` | gpt-6.3-astra | UI/UX 명세. 서브에이전트가 아닌 Codex 워커([bin/codex-worker](bin/codex-worker)) |
| team-lead | `test-engineer` | haiku | 테스트, 빌드, 린트, 타입 검사 실행과 반복 테스트 작성 |
| team-lead | `web-qa` | sonnet | 화면 동작, 접근성 검증과 스크린샷 수집 |
| team-lead, code-reviewer | `researcher` | sonnet (Claude), gpt-6.1-terra (Codex) | 코드, git 이력, 웹, 공식 문서, 논문 조사 |
| code-reviewer | `hybrid-reviewer` | gpt-6.2-sol | 읽기 전용 검토 |
| code-reviewer | `hybrid-design-qa` | gpt-6.3-astra | 실제 화면과 명세 대조 |

- Claude 파인과 Codex 파인은 서로의 서브에이전트 정의를 쓸 수 없습니다.
- 자식의 `say`, `tmux`, `git commit/push`, `snapshot` 기록은 [bin/child-guard](bin/child-guard)가 거부합니다.

## 설정

### 프로젝트별 설정

- 대상 프로젝트에 `team/members.conf`가 있으면 저장소 기본값 대신 그 파일만 사용
- 저장소의 [team/members.conf](team/members.conf)를 복사해 수정

```text
# /path/to/project/team/members.conf
# tmux 세션 이름
SESSION=team2
MODE=hybrid
# role|model|effort
team-lead|claude-sonnet-5-5|high
code-reviewer|gpt-6.2-sol|medium
```

- 형식: `role|model|effort`, 줄 순서 = 패널 배치 순서
- `MODE=hybrid`는 Claude `team-lead`, Codex `code-reviewer` 두 줄만 이 순서로 허용 (다르면 기동 전 거부)
- 필수: `SESSION`, `role`, `model` (비었거나 형식 오류 시 경고 후 중단)
- `model`: 전체 모델 ID, 접두사로 공급자 결정 (`claude-*` Claude, `gpt-*` Codex)
- `effort`: `low`/`medium`/`high`/`xhigh`/`max` 중 모델 지원 값. 비우면 CLI 기본값(테두리에 `effort 비어 있음` 표시)

### 지침과 스킬

| 설정 파일 | 적용 방식 |
| --- | --- |
| `team/common/CLAUDE.md` | 대상 프로젝트 루트의 `CLAUDE.md`에 마커 블록으로 병합(심볼릭 링크면 실제 파일, 이미 있는 `@import` 줄은 중복하지 않음) |
| `team/common/AGENTS.md` | 커스터마이즈 가능한 팀 지침 원본. 대상 프로젝트 `AGENTS.md`에는 이 파일 경로를 가리키는 한 줄만 마커 블록으로 기록 |
| `team/hybrid/{역할}.md` | 두 파인의 역할 지침. 저장소 원본만 사용 |
| `team/roles/{역할}.md` | 6인 구성 전용. 프로젝트 `team/roles/` → 프로젝트 `team/{역할}.md`(예전 위치) → 저장소 기본 지침 순으로 사용 |
| `team/config.claude.sh`/`team/config.codex.sh` | 역할별 스킬/플러그인 배분. 프로젝트 파일이 있으면 기본 배분표를 통째로 대체 |
| `lib/team-core.md` | 6인 구성의 모든 역할 지침에 붙는 팀 공통, 통신 규칙. 저장소 원본만 읽음 |

- 6인 구성에 새 역할 추가 시 `team/roles/{역할}.md` 작성, 배분표에 스킬 배정
- 상세: [스킬, 플러그인 가이드](docs/guides/skill-allocation.md)

## 운영

### 세션 관리

```bash
tmux attach -t team2                          # 접속
tmux capture-pane -t team2:0.1 -p | tail -5    # 특정 패널 진행 확인
tmux kill-session -t team2                    # 종료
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
| `./bin/team restart-role <역할> [모델] [경로]` | 그 역할 파인만 재기동(세션, 다른 파인 유지) |
| `./bin/team tasks [Task_ID]` | Task별 인계 수, 전체 경과 시간, 지적 ID별 수정요청 횟수 |
| `./bin/say --status <파인\|역할>` | 대기 건수, 정체 원인과 경과 시간, 가장 오래된 요청 ID와 적재 시각 |
| `./bin/snapshot id\|record\|verify\|status` | 판정을 검증한 변경본 식별자에 묶고 스테이징, 커밋과 대조 [승인 스냅샷과 실행기](docs/guides/approval-snapshot.md) |
| `./bin/snapshot start\|hold\|release` | 작업 유형별 필수 단계 고정, 보류와 재개 지점 기록, 사용자 결정 뒤 보류 해제 |
| `./bin/snapshot checks` | 같은 변경본에 이미 기록된 검사 결과 조회(`record --reuse-checks`로 재사용) |
| `./bin/team usage <Task_ID>` | Task 구간의 Claude, Codex 사용량을 부모와 자식으로 나눠 표시, `start --budget` 대비 경고 |
| `bench/hybrid-compare.sh` | 기존 팀과 하이브리드를 격리 복제본, 비공개 tmux에서 교차 실행해 비교 [하이브리드 팀](docs/guides/hybrid-team.md) |
| `./bin/runner run\|status` | 고정 변경본에서 검사 명령을 격리 실행하는 선택 사용 파일럿 |

### 패널 간 메시지

```bash
say team-lead "[code-reviewer] Review complete."
say :0.0 "[code-reviewer] Tests passed."
SAY_NOWAIT=1 say code-reviewer "Stop the current task."   # 작업 중단
./bin/say team2:0.0 "..."                          # 팀 밖 셸에서
```

- 상대가 작업 중이면 큐에 쌓였다가 유휴 시 전달
- 보고 규칙, 장애 대응: [패널 메시징 가이드](docs/guides/pane-messaging.md)

### 로그

- 프롬프트, 툴 사용 기록: 대상 프로젝트 `.team-logs/{역할}.jsonl` (Claude/Codex 공통 형식, 자체 `.gitignore`로 커밋 제외)
- 런타임 생성 파일(지침, 스킬 링크 등): `.team/`

## 프로젝트 구조

```text
ai-setup/
├── setup-team.sh        # 팀 실행 진입점: tmux 세션, 패널 구성, 지침, 스킬 배치
├── bin/                 # 팀 패널 PATH에 등록되는 실행 파일
│   ├── team             # doctor/status/failures/retry
│   ├── say              # 패널 간 메시지 전송, 큐
│   ├── child-guard      # 자식 에이전트의 say, 커밋, 승인 기록 차단
│   ├── codex-worker     # team-lead가 Codex 워커 실행
│   ├── snapshot         # 검증 판정을 변경본에 결속
│   ├── log-hook         # 프롬프트, 툴 사용 로그 기록 훅
│   └── guard/git        # 0번 외 파인의 커밋 계열 git 명령 차단
├── lib/                 # 설치, 실행 스크립트 공용 모듈 (members.conf 파싱, 전송 실패 기록)
├── install/             # 환경별 의존성 설치 (wsl/mac/docker)
├── team/                # 기본 팀 구성, 역할 지침, 스킬 배분표 (hybrid/: 두 파인 지침과 자식 정의, roles/: 6인 역할 지침, common/: 대상 프로젝트 루트에 병합되는 파일)
├── .claude/agents/      # Claude 서브에이전트 정의 (setup이 대상 프로젝트로 복사)
├── .codex/agents/       # Codex 서브에이전트 정의 (design-qa.toml, researcher.toml)
├── CLAUDE.md/AGENTS.md  # 이 저장소 자체 지침 (AGENTS.md는 team/common/AGENTS.md를 가리키는 한 줄)
└── docs/                # 가이드, 설계 계획, 리뷰 판정
```
