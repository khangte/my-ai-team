# 하이브리드 팀 (두 파인 시범 구성)

0번 Claude Code `team-lead`가 작은 단일 파일 수정은 직접, 나머지 설계와 구현은 자식 에이전트로 처리하고 1번 Codex `code-reviewer`가 모든 코드 변경을 독립 검증하는 선택형 구성이다. 기본 6인 구성(`team/members.conf`)은 바뀌지 않는다. 설계 배경과 채택 기준은 [하이브리드 기획서](../hybrid-orchestration.md)에 있다.

## 켜기

대상 프로젝트에 [`team/examples/hybrid.conf`](../../team/examples/hybrid.conf)를 `team/members.conf`로 복사하고 `SESSION`을 고유한 이름으로 바꾼 뒤 `setup-team.sh <프로젝트>`로 기동한다.

```text
SESSION=myproj-hybrid
MODE=hybrid
team-lead|claude-sonnet-5-5|high
code-reviewer|gpt-6.2-sol|medium
```

- `MODE=hybrid`는 Claude `team-lead`와 Codex `code-reviewer` 두 줄만 이 순서로 허용한다. 다르면 기동 전에 거부한다. `MODE`를 빼거나 `MODE=six`면 기존 구성이다.
- 기동은 세션 옵션 `@team_mode=hybrid`를 붙인다. `snapshot`은 이 값으로 하이브리드 규칙을 적용한다.
- 지침은 [`team/hybrid/team-lead.md`](../../team/hybrid/team-lead.md), [`team/hybrid/code-reviewer.md`](../../team/hybrid/code-reviewer.md) 하나만 쓴다. 6인 역할 지침, `lib/team-core.md`, 인계 표, 팀원 표를 붙이지 않고 커밋 권한, 정직한 검증 같은 공통 규칙은 이 파일에 직접 적었다. 작업 경로 안내만 덧붙는다.
- 지침 크기(2026-12-21, `role_prompt_content` 출력): team-lead 24941 B에서 6776 B, code-reviewer `AGENTS.md` 14225 B에서 약 3.9 KB로 줄었다. 6인 구성의 지침은 바뀌지 않는다.
- 하이브리드 전용 자식 정의를 대상 프로젝트로 복사한다. 6인 구성으로 돌아오면 복사한 그대로인 것만 지운다.
- 하이브리드 team-lead에는 Playwright 플러그인을 더한다. 화면 증거는 `web-qa` 자식이 모은다. code-reviewer에는 Codex Playwright MCP(`CODEX_PLAYWRIGHT_ROLES`)를 더해 Design QA 자식이 실제 화면을 연다.
- 모델 배정(사용자 결정, 2026-12-21): UI/UX 명세와 Design QA는 Codex GPT-6.3 Astra, 프론트엔드 구현과 반려 수정은 Claude Sonnet 5.5(`claude-sonnet-5-5`), 독립 코드 리뷰는 Codex GPT-6.2 Sol, 리드와 백엔드는 Claude Sonnet 5.5다. 상주 파인은 두 개 그대로다.
- 자식은 부모 파인 cwd의 스킬만 쓸 수 있다. 하이브리드 team-lead의 superpowers 스킬은 리드, architect, 구현 역할 배분의 합집합이고, 자식 정의의 `skills:`가 역할에 맞는 것만 미리 싣는다(`hybrid-architect`는 `writing-plans`, 구현 자식은 `systematic-debugging`, `receiving-code-review`, `verification-before-completion`).
- 모델은 6인 기본과 같다. 자식은 `model: inherit`다. 다른 모델은 실험으로만 쓰고 비교 실행으로 확인한 뒤 바꾼다.

## 자식과 도구 범위

| 파인 | 자식 | 도구 |
| --- | --- | --- |
| team-lead | `hybrid-architect` (계획, 완료조건 대조) | Read, Grep, Glob, Bash, Write |
| team-lead | Codex 워커 `hybrid-ui-designer` (UI/UX 명세, `gpt-6.3-astra`, [`bin/codex-worker`](../../bin/codex-worker)로 실행) | Codex `workspace-write` 샌드박스 |
| team-lead | `hybrid-backend` (구현, 부모 모델 상속) | Read, Grep, Glob, Edit, Write, Bash |
| team-lead | `hybrid-frontend` (프론트엔드 구현과 반려 수정, `claude-sonnet-5-5` 고정) | Read, Grep, Glob, Edit, Write, Bash |
| team-lead | 기존 `researcher`, `test-engineer`, `web-qa` | 기존 정의 |
| code-reviewer | `hybrid-reviewer` (읽기 전용 검토) | Codex `sandbox_mode = "read-only"` |
| code-reviewer | `hybrid-design-qa` (Design QA, `gpt-6.3-astra`, 실제 화면과 명세 대조) | 부모의 Playwright MCP |
| code-reviewer | 기존 `researcher` | 기존 정의 |

- UI 명세 작성자는 Claude 자식이 아니라 Codex 워커다. team-lead가 Bash로 `codex-worker hybrid-ui-designer --task <id> --brief <요청 파일>`을 실행하면 [`lib/team-codex-worker.py`](../../lib/team-codex-worker.py)가 [`team/hybrid/workers/hybrid-ui-designer.toml`](../../team/hybrid/workers/hybrid-ui-designer.toml)의 모델, 추론, 샌드박스를 명시 인자로 넘겨 `codex exec`를 한 번 돌린다. 워커 정의는 대상 프로젝트에 복사하지 않아 code-reviewer가 자식으로 부를 수 없다.
- 워커 분리: CODEX_HOME은 `<프로젝트>/.team/codex-worker/.codex-home`(인증만 기본 홈에서 연결, 플러그인 끔)이라 code-reviewer 홈과 세션 기록이 섞이지 않고 `team usage`가 Codex 사용량으로 센다. `TMUX`, `TMUX_PANE`, say 상태 경로를 지운 환경에서 돌고 PATH 앞에 커밋 차단 git을 둔다. `TEAM_WORKER`가 있으면 `snapshot start/record/hold/release`를 거부하고 워커 안에서 다시 `codex-worker`를 부를 수 없다. team-lead가 아닌 파인(`@role`)과 Claude, Codex 자식(`child-guard`)은 `codex-worker`를 실행하지 못한다.
- 실행마다 `<git 공통 디렉터리>/team-workers/<Task>.jsonl`에 워커, 모델, 종료 코드, `thread_id`, 바뀐 경로(실행 전부터 있던 변경과 `.team` 제외), `--json` 이벤트 로그와 마지막 응답 경로를 남긴다.
- `hybrid-frontend`는 정의의 `model: claude-sonnet-5-5`로 고정한다. team-lead의 Agent 호출에 다른 `model` 인자가 있거나 `CLAUDE_CODE_SUBAGENT_MODEL`이 다른 모델이면 `child-guard`(`Agent|Task` PreToolUse)가 거부한다.
- UI 작업 흐름: Codex 워커가 명세를 쓰고, team-lead가 명세 경로를 `hybrid-frontend`에 넘겨 구현하고, `web-qa`가 화면 증거를 모은다. code-reviewer는 `hybrid-design-qa`로 실제 화면을 명세와 대조해 `ui-review`를 기록한 뒤 코드 `review`를 한다. 구현 지적은 `hybrid-frontend`, 명세 지적은 `hybrid-ui-designer`가 고친다. 워커나 프론트 자식이 실패하면 team-lead나 다른 자식이 대신하지 않고 보류한다.

- 도구를 명시한 자식에는 부모의 MCP 도구(Playwright 포함)가 노출되지 않는다. 2026-12-21 격리 실행에서 `hybrid-backend`, `hybrid-architect`는 Playwright 도구 0개, `web-qa`는 25개를 받았다.
- 두 파인 모두 `PreToolUse` 훅 [`bin/child-guard`](../../bin/child-guard)를 둔다. Claude Code와 Codex는 자식의 도구 호출에만 `agent_id`를 붙이므로, 자식의 `say`, `tmux`, `snapshot start/record/hold/release`, `git commit/push`만 거부한다. 래퍼(`env`, `rtk`, `timeout`)와 `sh -c`, `$(...)` 안쪽도 본다. 같은 실행에서 두 CLI 모두 자식의 `say`가 막히고 부모의 `say`는 통과했다.
- 자식이 끝나면 Claude는 `SubagentStop`, Codex는 부모 턴 안의 이벤트만 낸다. 파인의 `Stop` 훅(미보고 신호)은 부모 턴이 끝날 때 한 번만 돈다.

## 작업 흐름

1. team-lead가 `snapshot start --task <id> --kind <유형> [--budget <토큰>]`으로 필수 단계를 고정한다. 유형과 필수 단계는 [승인 스냅샷](approval-snapshot.md#작업-유형과-보류)에 있다.
2. 직접 구현했거나 구현 자식의 결과를 통합하고 `snapshot id <경로>`로 식별자를 만든다. 계획 작업은 `hybrid-architect`의 대조 결과를 team-lead가 `criteria`로 기록한다.
3. team-lead가 code-reviewer에 Task, Kind, Revision, Changed files, Plan, Evidence, Tests를 한 번 보낸다. code-reviewer는 판정을 기록하고 한 번 회신한다. 정상 경로의 파인 간 전송은 두 건이다.
4. 반려되면 지적을 모아 `Owner`(구현 자식, 직접 구현이면 team-lead)가 고치고 새 식별자로 다시 요청한다. 작업 전체에서 반려된 변경본이 셋이 되면 `snapshot`이 보류한다. 사용자 결정 뒤 `snapshot release`로 푼다.
5. 커밋 전후 `snapshot verify --task <id> --staged|--commit HEAD --stage ...`. 필수 단계 지정 누락, 단계 순서 위반, 승인 뒤 변경, 판정자 권한 위반, 보류, 늦은 판정, 실패 판정은 모두 실패한다.

- 자식을 기다릴 때는 완료 이벤트를 쓴다. Claude team-lead는 결과가 바로 필요한 자식을 포그라운드로 호출하고, 백그라운드 자식은 완료 알림(`SubagentStop`)을 기다린다. Codex code-reviewer는 `wait_agent`를 쓴다. `sleep`이나 상태 반복 확인으로 기다리지 않는다. 2026-12-21 비교 실행에서 team-lead가 백그라운드 자식을 `sleep 45`로 기다렸고 자식은 11초에 끝났다.
- 지적 작성자는 그 경로를 쓴 쪽이다. 자식 흐름이면 자식이고, 직접 구현 경로면 team-lead다. 회신에 `Owner: F1=hybrid-backend, F2=hybrid-frontend`(하나면 `Owner: hybrid-backend`, 직접 구현이면 `Owner: F1=team-lead`)를 적으면 `team tasks`가 지적과 작성자별로 반려와 수정을 세어 교착을 표시한다. 자식 이름 여럿을 `=` 없이 나열하거나 경로를 적은 `Owner`는 어느 지적의 작성자인지 알 수 없어 세지 않는다.
- 단순한 읽기(파일 한두 개, `grep`, `git status`, `snapshot`, `team usage`)와 해석 여지 없는 문서 수정은 team-lead가 직접 한다.
- 직접 구현 경로: 고칠 파일이 하나이고, 요구와 완료조건이 분명하고, 테스트 명령을 알고, 위험이 낮고(UI, 보안, 인증, 권한, 비밀값, 데이터 삭제나 이전, 외부 공개 인터페이스가 아님), 원인이 불확실하지 않으면 team-lead가 직접 고친다. 유형은 `small`, `Owner: team-lead`이고 반려 수정도 team-lead가 한다. 같은 식별자로 `tests`를 기록하고 code-reviewer 리뷰는 생략하지 않는다. 조건이 깨지면 자식 흐름으로 바꾼다.
- 사용자가 위임을 지시하면 따른다. 복잡하거나 불확실한 작업, UI, 보안 작업은 자식 흐름을 쓴다. 서로 의존하지 않고 쓰는 경로가 겹치지 않는 자식만 병렬로 부른다.
- team-lead는 `snapshot id`, 테스트, `tests` 기록처럼 안전한 관련 단계를 `&&`로 묶어 실패하면 멈추게 하고, 이미 확인한 상태(방금 본 `git status`, 도구와 자식 목록)는 다시 조회하지 않는다. 승인 게이트는 그대로다.
- 자식이 돌린 테스트는 team-lead가 같은 식별자로 `tests` 단계에 `--check "명령=종료코드"`로 남긴다. code-reviewer는 `snapshot checks --task <id> <경로>`로 보고 `--reuse-checks`로 판정에 붙여 같은 명령을 다시 돌리지 않는다.
- `team usage <id>`가 Task 시작부터 지금까지 Claude, Codex 사용량을 부모와 자식으로 나눠 보여 준다. `--budget`(1 이상)을 줬으면 80%에서 경고하고, 다 쓰면(100% 이상) `초과`를 출력하고 종료 코드 3을 낸다. 지금보다 뒤 시각의 기록은 세지 않는다. team-lead는 경고에서 범위를 사용자와 정하고, 초과면 새 자식 호출과 재검증을 멈추고 보류한다.
- `team restart-role`은 실행 중 세션의 `@team_mode`와 지금 구성의 `MODE`가 다르면 거부한다. 방식을 바꿀 때는 `setup-team.sh`로 전체를 다시 기동한다.
- ai-setup 저장소 자체를 대상으로 하이브리드를 띄우면 기본 정의는 원본 그대로 두고 하이브리드 자식 정의만 복사해 `.git/info/exclude`에 올린다.

응답이 없으면 `say --status`, `team status`로 수신과 파인 세대를 확인한다. 수신이 불명확하면 다시 구현하지 않는다. 검증 파인이 멈추면 `snapshot hold --resume <재개 지점>`으로 보류하고 사용자에게 재기동 결정을 받는다.

## 비교 실행

```bash
bench/hybrid-compare.sh --target <대상 저장소> --task task.md --grade 'python3 -m pytest -q /path/hidden_tests' \
    --out /tmp/cmp --pairs 5 --timeout 1800 --team-conf team/examples/planned-change.conf
```

- 쌍마다 기존 팀과 하이브리드를 번갈아 먼저 실행한다. 실행마다 대상 저장소를 새로 복제하고 비공개 tmux 서버(`TMUX_TMPDIR`)와 별도 say 상태 디렉터리를 쓴다. 실행 중인 팀 세션과 상태를 건드리지 않는다.
- 두 방식에 같은 과제 파일과 완료 표시 지시를 준다. 채점 명령은 끝난 복제본 루트에서 실행하고 종료 코드 0이 성공이다. 숨은 테스트는 대상 저장소 밖에 둔다.
- `results.jsonl`에 실행마다 상태(완료, 시간 초과, 기동 실패), 기동과 승인 소요 시간, 성공, 승인(`approved`), 미커밋 변경 없음(`clean`), 커밋 수, 메시지, 큐 적재, 전송 실패, 재전송, 판정, 반려, 늦은 판정, 보류, 공급자별 사용량을 남긴다.
- 사용량은 [`lib/team-usage.py`](../../lib/team-usage.py)가 실행 구간(과제 입력부터 끝)만 센다. Claude는 대상 복제본과 역할 디렉터리의 대화 기록(자식 포함)에서 기록 시각과 `cwd`로 거르고, 같은 메시지 ID의 중간 사용량은 마지막 값만 센다(100, 5, 15로 갱신되면 15). Codex는 역할 홈 세션 기록의 누적값에서 구간 앞 누적값을 뺀다. 둘 다 부모와 자식(`subagents/`, `thread_source=subagent`)을 나눠 남긴다.
- 같은 `--out`으로 다시 실행하면 이전 `results.jsonl`, `summary.md`, `environment.txt`, `runs`를 `previous/<시각>-<pid>/`로 옮겨 보존한다.
- 기동은 `setup-team.sh`를 그대로 쓴다. 플러그인이나 스킬이 없으면 설치하므로, 비교 전에 같은 구성으로 한 번 기동해 둔다. Claude Code 2.1.353의 `Trust this repository?` 대화상자는 기동 대기에서 수락한다(이전에는 60초 뒤 기동 실패로 끝났다).
- 성공은 완료 표시, 채점 0, 새 커밋, 추적 파일의 미커밋 변경 없음, 보류 없음, 마지막 커밋의 `snapshot verify --commit HEAD`(과제 Task의 필수 단계) 통과를 모두 만족할 때다. Task ID는 `--task-id`나 과제 파일의 `Task ID <id>`에서 읽는다. 막힘, 미승인, 미커밋 실행은 채점이 통과해도 실패다.
- 소요 시간은 과제 입력부터 완료 표시 파일이 생긴 시각까지다. 재전송은 새 메시지 수(ID 기준), 메시지와 큐 적재도 ID 기준으로 센다. Codex 추론 토큰(`reasoning_in_output`)은 출력에 이미 들어 있어 합계에 더하지 않는다.

## 남은 확인

- 2026-12-21 독립 검토가 비공개 소켓에서 실제 두 파인을 기동해 작은 백엔드 수정 한 쌍을 비교했다. 두 방식 모두 승인된 커밋으로 끝났다. 여러 쌍 비교와 계획, UI 작업 비교는 아직 하지 않았다. 자식 차단과 도구 범위 확인은 `claude -p`, `codex exec` 격리 실행에서 얻었다.
- 2026-12-21 격리 실행(임시 저장소, tmux 밖): `codex-worker hybrid-ui-designer`가 실제 `codex exec`로 명세 파일을 쓰고 세션 기록의 모델이 모두 `gpt-6.3-astra`, 추론 `medium`이었다. 워커 안의 `git commit`과 `.git` 쓰기는 종료 코드 1로 실패했다. `claude -p --model haiku` 부모가 부른 `hybrid-frontend`는 자식 메시지가 모두 `claude-sonnet-5-5`였다(부모는 `claude-haiku-5-5`).
- code-reviewer 파인이 `hybrid-design-qa` 자식으로 Playwright 화면을 여는 실행, 실제 두 파인에서 UI 작업 한 건을 끝까지 돌리는 실행은 아직 하지 않았다. Codex 자식이 부모 Playwright MCP를 물려받는다는 가정에 기댄다.
- 워커 홈은 플러그인을 꺼도 Codex가 원격 카탈로그 캐시(약 42 MB)를 받는다. 워커 샌드박스는 프로젝트 전체가 쓰기 범위라 `.team` 아래 다른 역할 홈 파일을 건드리는 것은 막지 못한다.
- 판정자 확인은 tmux 파인의 `@role`과 `pane_pid` 조상 관계에 기댄다. 같은 사용자가 그 파인 안에서 실행하는 다른 프로세스나 `tmux set-option`으로 `@role`을 바꾸는 경우는 막지 않는다. Codex를 샌드박스(별도 PID 네임스페이스)로 돌리면 조상 관계를 볼 수 없어 판정자가 `-`가 된다. 이때 `snapshot`은 샌드박스라서 파인을 확인할 수 없다는 안내를 stderr에 남긴다. 팀 기동은 샌드박스를 끈다.
- 자식 정의의 `skills:` 미리 싣기는 문서화된 Claude Code 형식을 따랐고 실제 `claude -p` 실행으로는 확인하지 않았다.
- 커밋 차단은 team-lead가 verify를 실행하는 절차에 기댄다. git 훅으로 강제하지 않는다.
