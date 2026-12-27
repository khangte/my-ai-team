# 두 파인 팀

0번 Claude Code `claude`가 영향이 제한적인 저위험 수정은 직접, 나머지 설계와 구현은 자식 에이전트로 처리하고 1번 Codex `codex`가 동작 변경을 독립 검증하고 UI 명세와 리뷰의 작은 지적 수정만 직접 커밋하는 두 파인 구성이다. 이 브랜치의 유일한 구성이다.

## 켜기

기본 [`team/members.conf`](../../team/members.conf)가 이 구성이다. 바꾸려면 대상 프로젝트에 `team/members.conf`를 복사해 `SESSION`을 고유한 이름으로 바꾼 뒤 `setup-team.sh <프로젝트>`로 기동한다.

```text
SESSION=myproj-team
claude-sonnet-5-5|high
gpt-6.2-sol|medium
```

- 모델 줄은 `model|effort` 두 줄만, 첫 줄 `claude-*`(0번 파인), 둘째 줄 `gpt-*`(1번 파인) 순서로 허용한다. 다르면 기동 전에 거부한다.
- `snapshot`은 `@role`이 있는 팀 파인에서 실행하면 판정 권한과 필수 단계 규칙을 적용한다.
- 두 파인은 프로젝트 루트에서 뜬다. `.team/`에는 런타임 파일, Claude 세션 ID 기록, Codex 격리 홈만 둔다.
- 지침은 [`team/prompts/`](../../team/prompts/)에 공통(`common.md`), 0번 파인(`CLAUDE.md`), 1번 파인(`AGENTS.md`)으로 나눠 둔다. setup은 파인을 띄울 때 공통과 자기 지침만 이어 주입한다(Claude는 `--append-system-prompt-file`, Codex는 격리 홈의 `AGENTS.md`). 프로젝트의 `CLAUDE.md`, `AGENTS.md`는 건드리지 않으며 원래 내용은 그대로 함께 적용된다. 주입한 지침은 Claude 자식에게 전달되지 않으므로 자식에게 필요한 규칙은 자식 정의에 둔다. 훅(`hooks.json`)은 `.team/codex/.codex-home`에 생성하므로 프로젝트의 `.codex`는 건드리지 않는다.
- 자식 정의(`.claude/agents/`, `.codex/agents/`)를 대상 프로젝트로 복사한다.
- Playwright 플러그인은 목록 전체의 일부로 claude(Claude 프로젝트 local 범위)와 codex(Codex 격리 홈) 양쪽에 설치된다. `design-qa` 자식이 실제 화면을 열어 검증하고 증거를 남긴다.
- 플러그인은 `team/config.claude.sh`, `team/config.codex.sh`의 목록 전체를 이 프로젝트에만 설치한다(Claude는 `--scope local`). 개별 스킬은 같은 파일의 `CLAUDE_SKILLS`, `CODEX_SKILLS`에 폴더 경로를 적어 연결한다.
- 모델 배정(사용자 결정, 2026-12-21): UI/UX 명세와 Design QA는 Codex GPT-6.3 Astra, 프론트엔드 구현과 반려 수정은 Claude Sonnet 5.5(`claude-sonnet-5-5`), 독립 코드 리뷰는 Codex GPT-6.2 Sol, 리드와 백엔드는 Claude Sonnet 5.5다. 2026-12-28에 `backend`와 `frontend`를 `implementer`로 합치고 `test-engineer`를 없앴다. `web-qa`는 `design-qa`에 합쳤다. 구현 모델은 `sonnet` 고정 그대로다. 상주 파인은 두 개 그대로다.
- 자식은 프로젝트의 스킬과 플러그인을 쓴다. 자식 정의의 `skills:`가 역할에 맞는 superpowers 스킬(`superpowers:writing-plans` 등)을 미리 싣는다. 이 이름 형식은 실제 Claude에서 확인하지 못했다.
- Claude 자식의 `model`과 `effort`는 정의에 고정한다. 다른 모델은 실험으로만 쓰고 확인한 뒤 바꾼다.

## 자식과 도구 범위

| 파인 | 자식 | 도구 |
| --- | --- | --- |
| claude | `architect` (계획, 완료조건 대조, `opus` 고정) | Read, Grep, Glob, Bash, Write |
| claude | `implementer` (화면, 서버 구현과 테스트, 반려 수정, `sonnet` 고정) | Read, Grep, Glob, Edit, Write, Bash |
| claude | 기존 `researcher` | 기존 정의 |
| codex | `ui-designer` (UI/UX 명세, `gpt-6.3-astra`) | Codex `workspace-write` 샌드박스 |
| codex | `design-qa` (Design QA, `gpt-6.3-astra`, 실제 화면과 명세 대조, 동작과 접근성 검증) | 부모의 Playwright MCP |
| codex | 기존 `researcher` | 기존 정의 |

- UI 명세 작성자는 1번 파인(Codex)의 자식 `ui-designer`([`.codex/agents/ui-designer.toml`](../../.codex/agents/ui-designer.toml))다. 0번 파인(Claude)이 `say codex "[claude] Task: <id>. Kind: ui-spec. Brief: <요청 파일>. Spec: <명세 경로>"`로 요청하면 1번 파인(Codex)이 자식으로 명세를 쓰고, 명세 경로만 직접 커밋(리뷰 없음)한 뒤 `Result: spec-committed`로 회신한다. 판단이 필요한 디자인 결정은 커밋 전에 `Result: decision-needed`에 `Options`와 `Recommended`를 붙여 회신한다. 0번은 위임 범위 안에서 결정해 같은 작업 ID로 명세 요청에 결정을 덧붙인다. 사용자 결정이 필요할 때만 보류한다. 자식은 결과만 돌려주고 커밋, `say`, `snapshot` 기록은 부모가 한다.
- `implementer`는 정의의 `model: sonnet`로 고정한다. 0번 파인(Claude)의 Agent 호출에 다른 `model` 인자가 있거나 `CLAUDE_CODE_SUBAGENT_MODEL`이 다른 모델이면 `child-guard`(`Agent|Task` PreToolUse)가 거부한다.
- `ui`와 `ui-planned` 작업에서는 1번 파인(Codex)이 `ui-designer`가 쓴 명세를 커밋하면, 0번 파인(Claude)이 명세 경로를 `implementer`에 넘겨 구현하고, 화면이 뜨고 콘솔 오류가 없는지 직접 확인한 뒤 화면 주소를 붙여 검증을 요청한다. dev 서버는 회신을 받을 때까지 켜 둔다. 1번 파인(Codex)은 `design-qa`로 실제 화면을 명세와 대조해 `ui-review`를 기록한 뒤 코드 `review`를 한다. 구현 지적은 `implementer`, 명세 지적은 `ui-designer`가 고친다(0번 파인이 같은 형식으로 1번 파인에 재작성 요청).
- `design-qa`는 명세에 없어도 Playwright MCP로 키보드 탐색과 포커스 이동, 콘솔 오류, 네트워크 요청 실패를 확인한다. 호출자가 지정한 로컬 또는 격리된 테스트 환경에서 제공된 테스트 계정과 가상 데이터를 쓸 수 있다. 운영 계정 로그인, 실제 결제, 운영 데이터 변경은 금지한다. 인증정보는 화면 증거와 보고서에서 제외한다. 스크린샷은 따로 지정하지 않으면 `.team/evidence/<Task ID>/`에 둔다.

- 도구를 명시한 자식에는 부모의 MCP 도구(Playwright 포함)가 노출되지 않는다. 2026-12-21 격리 실행에서 `backend`(현재 `implementer`), `architect`는 Playwright 도구 0개, `web-qa`(2026-12-28 제거)는 25개를 받았다.
- 두 파인 모두 `PreToolUse` 훅 [`bin/child-guard`](../../bin/child-guard)를 둔다. Claude Code와 Codex는 자식의 도구 호출에만 `agent_id`를 붙이므로, 자식의 `say`, `tmux`, `snapshot start/record/hold/release`, `git commit/push`만 거부한다. 래퍼(`env`, `timeout`)와 `sh -c`, `$(...)` 안쪽도 본다. 같은 실행에서 두 CLI 모두 자식의 `say`가 막히고 부모의 `say`는 통과했다.
- 자식이 끝나면 Claude는 `SubagentStop`, Codex는 부모 턴 안의 이벤트만 낸다. 파인의 `Stop` 훅(미보고 신호)은 부모 턴이 끝날 때 한 번만 돈다.

## 1번 파인(Codex)의 커밋

- 대상은 두 가지뿐이고 둘 다 리뷰 없이 커밋하는 예외다. 그 밖의 변경은 파일을 고치지 않고 커밋하지 않는다.
  1. 리뷰의 작은 지적 직접 수정. 작은 지적은 지적 위치 국소 수정, 해석 여지 없음, 동작 의도 변경 없음, UI/보안/인증/권한/비밀값/데이터 삭제나 이전/외부 공개 인터페이스 아님을 모두 만족하는 것이다. 그 밖은 `changes-requested`다.
  2. UI 명세(`ui-designer` 결과).
- 작은 지적 흐름: 1번 파인(Codex)은 리뷰 때 고치지 않는다. 작은 지적만 남으면 review를 승인으로 기록하고 회신에 `Followups: F1 <경로, 문제, 고칠 방향>; ...`를 붙인다. 0번 파인(Claude)이 승인된 변경을 커밋한 뒤(Followups가 있을 때만) `say codex "[claude] Task: <id>. Committed: <sha>"`로 알리고, 회신 전까지 그 파일을 건드리지 않는다. 1번 파인(Codex)은 지적을 고치고 관련 테스트를 돌린 뒤 자기가 고친 경로만 `git commit -- <경로>`로 커밋하고 `Result: followup-committed. Commit: <sha>. Items: <F1...>. Tests: <...>`로 회신한다.
- 구현: [`bin/guard/git`](../../bin/guard/git)는 1번 파인(PATH 앞, `TEAM_GIT_COMMIT=1`)에서 `git commit ... -- <경로>`만 허용하고(경로 없는 commit은 공유 index에 0번 파인이 stage한 파일까지 담으므로 거부) `merge`, `cherry-pick`, `revert`, `am`, `rebase`, `pull`, `commit-tree`는 계속 막는다. 자식의 `commit`, `push`는 `child-guard` 훅이 거부한다.
- 한계: `TEAM_GIT_COMMIT`은 1번 파인에서 연 자식 프로세스도 물려받으므로 git 래퍼만으로는 자식을 막지 못한다. 자식 차단은 `child-guard`(Bash 훅)에 기댄다. 절대 경로 git이나 훅을 거치지 않는 도구는 지침으로만 막는다.
- `snapshot verify`는 0번 파인(Claude)의 커밋 게이트다. 1번 파인(Codex)의 followup, 명세 커밋은 `snapshot`을 거치지 않으므로 verify를 막지 않는다. 0번 파인(Claude)이 Followups 파일을 건드리지 않는 순서로 같은 변경이 섞이지 않게 한다.
- `CODEX_FULL_ACCESS=0`(sandbox `workspace-write`)이면 `.git`이 읽기 전용이라 커밋이 실패한다. setup이 git 공통 디렉터리를 `sandbox_workspace_write.writable_roots`로 추가한다.

## 작업 흐름

1. 0번 파인(Claude)이 `snapshot start --task <id> --kind <유형> [--budget <토큰>]`으로 필수 단계를 고정한다. 유형과 필수 단계는 [승인 스냅샷](approval-snapshot.md#작업-유형과-보류)에 있다.
2. 직접 구현했거나 구현 자식의 결과를 통합하고 `snapshot id <경로>`로 식별자를 만든다. 계획 작업은 완료조건 대조 결과를 0번 파인(Claude)이 `criteria`로 기록한다. 고위험 영역이나 설계 해석, 모듈 간 상호작용 검토가 필요하면 `architect`가 대조한다. 그 외에는 변경과 검사 결과로 0번이 직접 대조한다.
3. 시작 전에 변경 전체가 `trivial`에 해당한다고 판단했으면 검사 결과를 `tests`로 기록한다. 필수 단계가 `tests`뿐이면 5번으로 간다. 그 밖에는 0번 파인(Claude)이 1번 파인(Codex)에 Task, Kind, Revision, Changed files, Plan, URL, Tests를 한 번 보낸다. 1번 파인(Codex)은 판정을 기록하고 한 번 회신한다. 정상 경로의 파인 간 전송은 두 건이다. 코드 근거가 있지만 발생 조건이 불확실한 위험은 `Unverified`에 근거와 확인 방법을 적고, 이 위험만으로 반려하지 않는다. 0번 파인(Claude)은 커밋 전에 적힌 방법으로 확인하고, 확인하지 못하면 사용자에게 알린다.
4. 반려되면 지적을 모아 `Owner`(구현 자식, 직접 구현이면 claude)가 고치고 새 식별자로 다시 요청한다. 작업 전체에서 반려된 변경본이 셋이 되면 `snapshot`이 보류한다. 사용자 결정 뒤 `snapshot release`로 푼다.
5. 커밋 전후 `snapshot verify --task <id> --staged|--commit HEAD --stage ...`. 필수 단계 지정 누락, 단계 순서 위반, 승인 뒤 변경, 판정자 권한 위반, 보류, 늦은 판정, 실패 판정은 모두 실패한다.

- 자식 호출이 실패하면 호출한 파인이 원인과 이미 수행한 작업을 확인한다. 입력 누락, 경로 오류, 일시적 도구 오류처럼 원인이 분명하고 안전하게 복구할 수 있으면 원인을 보완해 같은 역할을 한 번만 재호출한다. 다시 실패하거나 복구가 어렵다면 1번 파인은 `blocked`로 0번에 알리고, 0번 파인은 `snapshot hold`로 원인과 재개 지점을 남긴 뒤 사용자에게 알린다. 명세 작성과 구현은 원래 담당이 맡는다.
- 자식을 기다릴 때는 완료 이벤트를 쓴다. Claude 0번 파인(Claude)은 결과가 바로 필요한 자식을 포그라운드로 호출하고, 백그라운드 자식은 완료 알림(`SubagentStop`)을 기다린다. Codex 1번 파인(Codex)은 `wait_agent`를 쓴다. `sleep`이나 상태 반복 확인으로 기다리지 않는다. 2026-12-21 비교 실행에서 0번 파인(Claude)이 백그라운드 자식을 `sleep 45`로 기다렸고 자식은 11초에 끝났다.
- 지적 작성자는 그 경로를 쓴 쪽이다. 자식 흐름이면 자식이고, 직접 구현 경로면 0번 파인(Claude)다. 회신에 `Owner: F1=implementer, F2=claude`(하나면 `Owner: implementer`, 직접 구현이면 `Owner: F1=claude`)를 적는다.
- 단순한 읽기(파일 한두 개, `grep`, `git status`, `snapshot`, `team usage`)와 해석 여지 없는 문서 수정은 0번 파인(Claude)이 직접 한다.
- 직접 구현 경로: 요구와 완료조건이 분명하고 영향이 제한적이며 관련 테스트와 문서까지 함께 처리할 수 있고, 위험이 낮고(보안, 인증, 권한, 비밀값, 데이터 삭제나 이전, 외부 공개 인터페이스가 아님), 원인이 분명하면 0번 파인(Claude)이 직접 고친다. 일반적인 직접 수정 유형은 `small`, `Owner: claude`이고 반려 수정도 0번 파인(Claude)이 한다. 같은 식별자로 `tests`를 기록하고 codex 리뷰는 생략하지 않는다. 조건이 깨지면 자식 흐름으로 바꾼다.
- UI의 직접 구현은 위 조건을 만족하는 기존 화면 한 파일의 문구 변경이나 기존 디자인에 맞춘 단일 요소 스타일 수정에 한한다. 레이아웃, 동작, 접근성, 공통 스타일에 영향이 없어야 한다. 0번 파인이 변경 화면을 직접 확인해 코드 리뷰 요청에 결과를 포함하고, 1번 파인이 `review`에서 함께 검토한다. 의미가 그대로인 오탈자만 고치는 `trivial`은 화면을 확인하고 검사 결과를 기록한 뒤 독립 리뷰를 생략한다. 영향이 불분명하면 처음부터 `ui` 또는 `ui-planned`로 시작한다.
- 사용자가 위임을 지시하면 따른다. 복잡하거나 불확실한 작업, 위 예외를 벗어나는 UI, 보안 작업은 자식 흐름을 쓴다. 서로 의존하지 않고 쓰는 경로가 겹치지 않는 자식만 병렬로 부른다.
- 0번 파인(Claude)은 `snapshot id`, 테스트, `tests` 기록처럼 안전한 관련 단계를 `&&`로 묶어 실패하면 멈추게 하고, 이미 확인한 상태(방금 본 `git status`, 도구와 자식 목록)는 다시 조회하지 않는다. 승인 게이트는 그대로다.
- 자식이 돌린 테스트는 0번 파인(Claude)이 같은 식별자로 `tests` 단계에 `--check "명령=종료코드"`로 남긴다. 1번 파인(Codex)은 `snapshot checks --task <id> <경로>`로 보고 `--reuse-checks`로 판정에 붙여 같은 명령을 다시 돌리지 않는다.
- `team usage <id>`가 Task 시작부터 지금까지 Claude, Codex 사용량을 부모와 자식으로 나눠 보여 준다. `--budget`(1 이상)을 줬으면 80%에서 경고하고, 다 쓰면(100% 이상) `초과`를 출력하고 종료 코드 3을 낸다. 지금보다 뒤 시각의 기록은 세지 않는다. Claude는 `.team/_runtime/claude-sessions`에 기록된 세션(자식 포함)만, Codex는 `.team/codex/.codex-home/sessions`의 기록만 센다. 0번 파인(Claude)은 경고에서 범위를 사용자와 정하고, 초과면 새 자식 호출과 재검증을 멈추고 보류한다.
- `team restart-role`은 그 역할 파인만 다시 띄운다. Claude 파인은 새 세션 ID를 `.team/_runtime/claude-sessions`에 덧붙인다.
- ai-setup 저장소 자체를 대상으로 팀을 띄우면 기본 정의는 원본 그대로 두고 팀 자식 정의만 복사해 `.git/info/exclude`에 올린다.

응답이 없으면 `say --status`, `team status`로 수신과 파인 세대를 확인한다. 수신이 불명확하면 다시 구현하지 않는다. 검증 파인이 멈추면 `snapshot hold --resume <재개 지점>`으로 보류하고 사용자에게 재기동 결정을 받는다.

## 남은 확인

- 2026-12-21 독립 검토가 비공개 소켓에서 실제 두 파인을 기동해 작은 백엔드 수정 한 쌍을 비교했다. 두 방식 모두 승인된 커밋으로 끝났다. 여러 쌍 비교와 계획, UI 작업 비교는 아직 하지 않았다. 자식 차단과 도구 범위 확인은 `claude -p`, `codex exec` 격리 실행에서 얻었다.
- 2026-12-21 격리 실행(임시 저장소, tmux 밖): `claude -p --model haiku` 부모가 부른 `frontend`(현재 `implementer`)는 자식 메시지가 모두 `claude-sonnet-5-5`였다(부모는 `claude-haiku-5-5`).
- 2026-12-28 격리 실행(임시 저장소, `codex exec`, `workspace-write`): `design-qa` 자식이 부모의 Playwright MCP를 물려받아 화면을 직접 열고 심어 둔 결함을 찾았다. 프로젝트를 신뢰하지 않으면 `.codex/agents` 정의가 등록되지 않는다. 실제 두 파인에서 UI 작업 한 건을 끝까지 돌리는 실행은 아직 하지 않았다.
- `ui-designer` 자식을 1번 파인(Codex)이 부르는 실행과 `CODEX_FULL_ACCESS=0`에서의 커밋은 실제 파인으로 확인하지 않았다.
- 판정자 확인은 tmux 파인의 `@role`과 `pane_pid` 조상 관계에 기댄다. 같은 사용자가 그 파인 안에서 실행하는 다른 프로세스나 `tmux set-option`으로 `@role`을 바꾸는 경우는 막지 않는다. Codex를 샌드박스(별도 PID 네임스페이스)로 돌리면 조상 관계를 볼 수 없어 판정자가 `-`가 된다. 이때 `snapshot`은 샌드박스라서 파인을 확인할 수 없다는 안내를 stderr에 남긴다. 팀 기동은 샌드박스를 끈다.
- 자식 정의의 `skills:` 미리 싣기는 문서화된 Claude Code 형식을 따랐고 실제 `claude -p` 실행으로는 확인하지 않았다.
- 커밋 차단은 0번 파인(Claude)이 verify를 실행하는 절차에 기댄다. git 훅으로 강제하지 않는다. 1번 파인(Codex)의 커밋 허용이 자식에게 새지 않는 것은 `child-guard` 훅에 기댄다.
