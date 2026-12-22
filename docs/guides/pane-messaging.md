# 파인 간 통신

- 최초 작성일: 2026-09-18
- 현행 설명 정리일: 2026-11-10

일상 사용법, 현재 코드의 동작, 한계를 안내한다.
현재 설명은 [bin/say](../../bin/say)와 [setup-team.sh](../../setup-team.sh)를 대조한 것이며, 이번 문서 정리에서 실기동을 재검증하지 않았다.

## 사용법

팀 pane에서는 역할명이나 pane 번호로 보내고, 팀 밖 셸에서는 세션명까지 지정한다.
메시지 본문은 영어로 간결하게 쓴다. 보고 형식은 [팀 지침](../../team/prompts/common.md)을 따른다.

```bash
say claude "[codex] Task: 1. Result: approved."
say :0.0 "[codex] Task: 1. Result: approved."
./bin/say team1:claude "[codex] Task: 1. Result: approved."
```

상대가 작업 중이면 큐에 넣고 즉시 반환하므로 발신자는 기다리지 않는다.
작업을 즉시 중단시켜야 할 때는 `SAY_NOWAIT=1 say codex "Stop the current task."`로 큐를 우회한다.
다음 담당자에게 넘긴 사실만으로 0번 파인(Claude)에 사본을 보내지 않는다. 차단, 사용자 결정 필요, 범위 변경은 종결 전에도 보고한다.

### 재제출과 역할 재기동

- `team retry <실패_ID>`: 같은 실패 ID는 한 번만 재제출한다. 다시 실행하면 거절하고 앞서 만든 새 요청 ID를 보여 준다. 재제출 자체가 실패하면 표식을 되돌려 다시 시도할 수 있다.
- `team restart-role <역할> [모델] [경로]`: 그 역할 파인만 재기동하고 세션, 다른 파인은 유지한다. 자기 파인은 재기동할 수 없다.
- 모델(`claude-*`, `gpt-*`)을 주면 프로젝트 `team/members.conf`의 그 역할 줄 모델만 바꾸고 새 공급자로 재기동한다(예: Codex 한도 시 Claude로 전환). 프로젝트 파일이 없으면 거부하고, 재기동이 실패하면 원래 모델로 되돌린다.

## 현재 동작

### 유휴 판정

`bin/say`의 `is_busy`가 busy 마커와 화면의 경과시간 스피너를 함께 확인한다.
구현 원문은 링크한 코드에 있으며, 여기에 별도 함수 사본을 유지하지 않는다.

- busy 마커가 있고 경과시간 스피너가 보이면 작업 중으로 판단한다. 약 30분 넘게 대기한 큐는 `team status`에 지연으로 표시되며, 유휴 상태를 기다린다.
- 스피너가 없으면 인터럽트 문구를 확인한다. 45초 유예는 `say`가 선점하고 시작 훅에서 아직 확인하지 않은 마커에 적용한다. 시작 훅으로 확인된 턴은 종료 훅, 세션 시작 훅 또는 인터럽트 문구가 나올 때까지 작업 중으로 본다. Claude가 취소한 입력을 프롬프트로 돌려놓고 종료 신호도 남기지 않으면 큐는 그대로 대기한다. 해당 입력을 다시 제출해 턴을 정상 종료하거나 세션을 재기동하면 큐 처리를 재개한다.
- 마커 디렉터리가 있으나 해당 마커가 없으면 유휴로 본다. 디렉터리 자체가 없는 세션에서는 화면 스피너 검사로 폴백한다.
- `deliver`가 전송 시 busy 마커를 직접 생성한다. Claude와 Codex의 턴 시작 훅도 busy를 기록하며, 두 공급자의 Stop, SessionStart 훅은 남은 busy를 정리한다.

### 큐와 전송

| 상태 | 동작 |
| --- | --- |
| 유휴 + 빈 큐 | 즉시 전송 시도 |
| 작업 중 | 큐에 적재하고 반환 |
| 유휴지만 기존 큐가 있음 | 기존 큐 뒤에 적재 |
| `SAY_NOWAIT=1` | 큐를 우회해 즉시 전송 |

busy 마커 한 줄은 `<상태> <서버 세대> <파인 세대>`다. 상태는 `say`(제출 선점), `hook`(턴 시작 훅), `start`(역할 재기동)이고, 서버 세대는 tmux `#{pid}:#{start_time}`, 파인 세대는 `#{pane_pid}`다. tmux 서버가 재시작되면 세션과 파인 고유 ID가 재사용될 수 있다. 그래서 `say`는 서버 세대가 다르거나, 세대 칸이 없는 이전 형식 마커가 서버 시작보다 먼저 만들어졌거나, 파인 세대가 다르면 그 마커를 `team-busy/stale/<키>.<epoch>.<server|pane>`로 격리하고 유휴로 본다. 같은 세대의 `hook`은 경과 시간만으로 풀지 않는다. 격리했거나 마커가 없는 파인도 `@team_start_state`가 `starting`이나 `failed`이거나 화면 스피너가 돌면 busy로 본다. 시작과 해제 훅은 생성 시점의 세대를 명령에 고정하므로, 교체 전 파인의 늦은 해제는 다른 파인 세대의 마커를 지우지 않는다. 본문 입력 뒤 Enter 전에 `pane_pid`가 바뀌면 Enter를 보내지 않고 요청을 큐에 남긴다.
상태 마커 키는 tmux의 세션, pane 고유 ID를 사용한다. 큐 키는 해석된 논리 주소(`세션:창.pane`)를 사용하므로 같은 주소로 재기동한 팀에서도 큐를 다시 처리할 수 있다.
기본 경로는 `$HOME/.cache/team-busy`, `team-say`, `team-say-queue`이며 각각 `SAY_BUSY_DIR`, `SAY_REPORT_DIR`, `SAY_QUEUE_DIR`로 바꿀 수 있다.

pane별 watcher와 큐 변경은 `mkdir` 락으로 조정한다. watcher는 3초 간격으로 유휴를 확인하며 대기에는 상한을 둔다.
전송 실패는 항목별 최대 3회 시도하고, 계속 실패하면 `team-say-queue/dropped.log`에 기록한 뒤 항목을 제거한다.
Stop 훅은 busy 정리 후 `say --drain-one`을 예약하고, 팀 기동 시에도 남은 큐 처리를 재개한다.
Claude `StopFailure`(API 오류, 한도)는 Stop과 같은 명령을 실행한다. Codex `Interrupt`(사용자 중단)는 미보고 신호 없이 busy만 풀고 큐를 흘린다.

`say` 호출 하나는 16자리 hex 요청 ID 하나를 가진다(`team retry`는 `SAY_MESSAGE_ID`로 새 ID를 넘긴다).
큐 한 줄은 `id<TAB>역할<TAB>프로젝트<TAB>적재 epoch<TAB>본문`이다. 적재 epoch이 없는 4칸 줄도 이전 형식으로 읽는다. watcher는 보내기 전에 대상 파인의 역할과 프로젝트를 다시 읽고 줄의 역할, 프로젝트를 대상 파인의 현재 `@role`, `@project`와 대조한다.
다르면 보내지 않고 실패 기록(`reason=role_changed`, `project_changed`, 원래 역할)으로 옮긴 뒤 다음 줄로 넘어간다. `team retry`가 원래 역할의 현재 파인으로 보낸다.
본문만 있는 기존 형식 줄은 대조 없이 그대로 보낸다.

`say --status <파인|역할>`은 상태를 바꾸지 않고 `대기 N건, 원인 <reason> N초째, 가장 오래된 <id> <적재 시각>`을 한 줄로 출력한다. `team status`도 같은 출력을 쓴다. 원인은 watcher가 `<큐>.wait`에 남긴 `hook`, `spinner`, `say-grace`, `start-grace`, `start-not-ready`, `pane-unavailable` 중 하나다. watcher 없이 큐만 남았으면 `watcher 없음(say --drain <주소>)`으로 표시하므로, Stop 훅이 오지 않는 수동 파인에서는 그 명령으로 다시 흘린다.

### 수신 상태

`say`는 `send-keys` 전에 `<busy 키>.pending`에 요청 ID, 발신, 수신 역할, 세대(`pane_pid`), 본문 다이제스트를 쓴다. 대상 파인의 `UserPromptSubmit` 훅이 받은 prompt의 다이제스트가 같으면 `.received`로 옮긴다. 다이제스트는 공백을 정규화한 sha256이며 본문은 남기지 않는다.

| `team status` 표시 | 뜻 | 확인 |
| --- | --- | --- |
| `제출 추정` | 입력창 잔류 없이 제출했고 45초가 지나지 않았다 | 잠시 뒤 다시 본다 |
| `수신 확인` | 대상 에이전트가 같은 본문으로 턴을 시작했다 | — |
| `수신 미확인 — 파인 화면 확인` | 45초가 지나도록 훅이 같은 본문을 받지 못했다 | 파인 화면에서 입력창, 오류를 본다 |
| `수신 미확인(파인 교체)` | 제출 뒤 파인 프로세스가 바뀌었다(재기동) | 필요하면 다시 보낸다 |
| `수신 확인 미지원(재기동 후 표시)` | 파인이 수신 확인 훅 이전 설정으로 기동됐다(`@team_receipt` 없음) | 재기동 뒤부터 표시된다 |

요청 ID별 원장은 `team-busy/events.jsonl`이다. `queued`(큐 적재), `submitted`(입력 제출), `received`(수신 훅 확인), `finished`(그 요청으로 시작한 턴의 Stop), `failed`(실패 기록) 이벤트를 남기고, `team retry`의 재제출은 `retry_of`로 원래 요청을 잇는다. 원래 요청에 `received`가 있으면 `team retry`는 중복 실행을 막기 위해 재제출하지 않는다. 수신 훅은 턴마다 `.turn`을 새로 쓰므로, 사용자가 직접 입력한 턴이 이전 요청의 종료로 기록되지 않는다. 받은 요청이 `Result: note`인 턴은 Stop 훅이 종료만 기록하고 claude 미보고 신호를 생략한다.

`team failures`는 실패마다 이유(`retries_exhausted`, `role_changed`, `project_changed`)와 재제출 여부를 보여 준다. 같은 실패 ID는 한 번만 재제출된다(`retried/<실패 ID>` 표식). 재제출한 실패는 `team status`의 실패 수에서 빠진다.

### 보고 마커와 종료 신호

보고 마커는 수신자를 구분하지 않는 ‘이번 턴에 보고했는가’ 상태다. `say`가 큐에 적재하거나 즉시 전송 경로를 처리할 때 기록한다.
Claude, Codex 모두 생성된 `UserPromptSubmit` 훅이 보고 마커를 초기화한다.
claude 외 팀원의 Stop은 마커가 있으면 소비하고, 없으면 0번 파인(Claude)에 미보고 종료 신호를 보낸다.
0번 파인(Claude)의 Stop은 자기 자신에게 종료 신호를 보내지 않는다.

`say`는 본문에 `Task: {id}`가 있고 `Result: {종류}`가 `question`, `note`가 아닐 때만 마커를 기록한다.
진행 질문과 참고 알림만 보낸 턴은 보고로 세지 않으므로 Stop이 0번 파인(Claude)에 미보고 신호를 보낸다.

watcher가 큐 항목을 실패 기록으로 옮기면(3회 전송 실패, 대상 역할, 프로젝트 변경) 대상이 0번 파인(Claude)이 아닐 때 0번 파인(Claude)에 알린다.
알림 형식은 `[say] Task: {본문의 Task 값 또는 -}. Result: note. Delivery failed to {역할}. Failure: {실패 ID}. Check: team failures`다.
알림은 `TMUX_PANE` 없이 보내 발신 파인의 보고 마커를 남기지 않는다.

## 한계와 확인 방법

- busy 판정에는 화면 문구와 시간 기준이 포함된다. 크래시, 인터럽트, 렌더링 지연에서 완전한 작업 상태 보장은 어렵다.
- 큐 적재 성공이 최종 수신을 보장하지 않는다. 전송 경고, 남은 큐, `dropped.log`와 해당 pane 상태를 확인한다.
- 수신 상태는 파인마다 마지막 전달 한 건만 추적한다. 새 제출이 이전 미확인 기록을 덮어쓴다.
- 형식 기반 보고 판정은 문자열 패턴만 본다. `Task:`와 `Result:`가 있으면 표에 없는 종류도 보고로 센다.
- 대상이 0번 파인(Claude)인 메시지가 실패하면 알릴 곳이 없다. 0번 파인(Claude)은 `team status`의 전송 실패 수로 확인한다.
- `@team_receipt`가 없는 파인(이전 설정으로 기동)은 수신 상태를 표시하지 않는다. 그 파인을 재기동하면 표시된다.
- 수신 확인은 공급자 TUI가 `UserPromptSubmit` 훅에 입력 본문 전체를 넘긴다는 가정에 기댄다. 다르면 그 공급자는 `수신 미확인`으로 남는다(본문을 다시 보내지는 않는다).
- `tmux send-keys` 직접 실행은 큐를 우회한다. 팀 pane 간 전달은 `say`를 사용한다.
- 자동 미보고 신호가 오면 0번 파인(Claude)은 해당 pane만 확인한다. 정상 흐름에서는 반복 폴링하지 않는다.

## 참고

- 구현: [bin/say](../../bin/say), [setup-team.sh](../../setup-team.sh)의 `stop_hook_cmd_for_role`, `start_claude_in_pane`, `write_codex_role_agents`
- 팀 지침: [team/prompts/common.md](../../team/prompts/common.md)
- 관련 문서: [토큰 비용 가이드](token-cost.md), [README의 패널 간 메시지](../../README.md#패널-간-메시지)
