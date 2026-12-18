# 세션 메시지·스킬·역할 인계 개선 제안

2026-12-03 · 조사 기준 커밋 `63c8198`

**추천 순서**　먼저 `say`에서 대기와 실제 수신을 구분하고, 역할별 지시·보고 경로를 한 곳에서 관리한다. 그다음 각 파인에 어떤 스킬과 플러그인이 실제로 적용됐는지 확인할 수 있게 한다. Claude의 세션 간 알림과 Codex App Server는 기존 혼합 운영의 전달 계약을 확인한 뒤 좁은 범위에서 검토한다.

이 문서는 현재 Claude Code `2.1.335`와 Codex `0.172.0`의 설치 버전 및 공식 문서를 기준으로 한 제안이다. 계정별 기능 가용성과 새 방식의 효과는 미검증이다. 작업 범위는 제안서이며, 운영 팀의 구성과 세션은 조사 중 그대로 두었다.

## 우선순위와 일상 사용 변화

| 순서 | 바꿀 것 | 일상에서 달라지는 점 |
| --- | --- | --- |
| **P0 · 세션 메시지** | `say`의 큐 등록, 제출 추정, 턴 시작을 구분하고 중단·실패 훅을 큐 상태에 반영 | `say code-reviewer …` 뒤 `team status`에서 대기인지, 수신 턴이 시작됐는지, 확인이 필요한지 판별한다. |
| **P0 · 지시·보고** | 역할별 인계와 예외 경로를 한 표로 관리하고, 같은 작업 ID로 지시·검수·승인을 연결 | 담당자는 다음 수신자와 증거 경로만 찾으면 된다. team-lead는 차단·판정·최종 승인에 응답한다. |
| **P1 · 플러그인·스킬** | 역할별 적용 결과를 노출하고, 비용·중복 후보를 하나씩 조정 | 브라우저 QA, 설계 스킬, 종료 훅이 빠졌을 때 선택 규칙, 원본·버전, 신뢰 상태 중 어느 단계에서 막혔는지 확인한다. |
| **P2 · 공급자 네이티브 기능** | Claude 유휴 알림 또는 Codex 한 역할의 구조화 전송을 조건부 검토 | 문제가 지속되는 경로에서만 화면 판독·수동 상태 확인을 줄일 수 있는지 비교한다. |

## 1. 세션 간 메시지와 큐

기존 실측에서 요청 37건 중 36건의 수신 턴이 확인됐다. 한 건은 `submit_ok` 이후 `turn_started`가 없었고, 남은 busy 표시가 실험 도구의 유휴 판정을 지연시켰다. 총 전달 P95는 48.9초, 유휴 후 전달 P95는 2.1초였다. 이 표본의 총 전달에는 수신자의 작업 대기가 섞여 있다. 개선 대상으로는 이미 유휴인 수신자에서의 지연, 수신 미확인, 상태 복구를 잡는다. [기준선 전달 결과](baseline/2026-12-03-hybrid-tmux-live.md#전달-요청-37건), [타임아웃 원인](guides/team-baseline.md#small_change-warm-2건-시간-초과의-원인)

### P0. `say`의 수신 상태와 복구를 명확하게 한다

1. **공통 상태를 표시한다.** 기존 `team status`에 `대기`, `제출 추정`, `수신 확인`, `수신 미확인`, `전송 실패`를 표시한다. 메시지 ID와 발신·수신 역할, 파인 세대, 상태만 추적한다. 유휴 파인에 입력을 넣은 뒤 시작 훅이 관측되면 수신 확인으로 바꾼다. 훅이 없거나 같은 입력인지 확인할 수 없으면 미확인으로 남기며, 제출 추정 성공만으로 본문을 다시 보내지 않는다. [현행 `say` 전송](../bin/say#L130-L199), [현행 상태 조회](../bin/team#L104-L156)
2. **임시 busy와 실제 작업 중을 구분한다.** 시작 전 선점 표시와 시작 훅이 확인한 턴을 따로 관리한다. 선점 유예가 끝나면 시작 미확인으로 표시하고 현재 파인 세대와 화면 상태를 확인한다. 실제 시작을 관측한 턴은 해당 턴의 종료나 중단·실패 신호가 있을 때 정리한다. 일반 운영 훅에도 Claude `StopFailure`, Codex `Interrupt`를 지원 버전에서 활용한다. 계측 경로에는 이미 이 이벤트를 기록하는 코드가 있다. `SessionEnd`는 세션 정리에 쓰고, 갑작스러운 종료에는 파인 생존과 세대 확인을 사용한다. Stop 이후의 drain과 watcher가 같은 상태를 읽게 한다. [훅 생성부](../setup-team.sh#L499-L525), [Codex 훅 생성부](../setup-team.sh#L598-L616), [Claude 훅](https://code.claude.com/docs/en/hooks#stopfailure), [Codex 훅](https://learn.chatgpt.com/docs/hooks)
3. **재제출 대상을 고정한다.** 이전 큐를 복구할 때 프로젝트와 수신 역할을 대조한다. 파인 번호만 같고 역할이 바뀌었거나 수신 여부가 불명확하면 보류한다. `team retry`에는 동일 실패 ID의 중복 재제출 방지와 그 결과 표시를 제안한다. 같은 논리 메시지를 운영자가 다시 제출하면 새 요청으로 세고, 이전 실패를 새 요청에 물려주지 않는다. 자동 시도는 해당 요청의 시도 횟수로 센다. [현재 큐 주소](guides/pane-messaging.md#큐와-전송), [재제출 계약](../README.md#진단과-상태), [전달 집계 판정](architect-review/10_delivery-accounting.md)

사용자는 기존 `say` 명령으로 보낸 뒤 상태와 실패 ID를 확인한다. 수신 미확인일 때는 먼저 수신 여부를 확인하고, 실제 실패의 재제출은 기존 `team retry`에서 처리한다. 검증은 가짜 TUI로 busy FIFO, 훅 누락, 중단·실패, 파인 교체, 같은 실패 ID의 두 번 호출, 재제출 성공을 재현한다. 같은 요청의 수신·실패가 여러 번 집계되거나 다른 역할에 큐가 전달되면 적용을 보류한다.

### P2. 공급자별 기능을 검토할 자리

| 기능 | 적합한 용도 | 적용을 제한하는 이유 |
| --- | --- | --- |
| Claude Code Cross-session messaging | 같은 머신의 Claude 역할 간 유휴 알림 한 건을 구독하는 보조 경로. 현재 생성 설정의 `crossSessionInbound: accept`는 업무 지시와 별도로 검토하고, 공용 큐 우회를 막으려면 팀 파인에서 네이티브 수신을 거절하는 설정을 후보로 삼는다. 알림 실험은 별도 세션에서 한다. | 네이티브 메시지는 작업 중 툴 호출 사이에도 도착하며 수신 정책에 따라 보류·거절된다. Claude 전용이므로 혼합 팀의 유휴 후 FIFO나 리뷰 승인 경로에 그대로 적용할 수 없다. [현재 수신 설정](../setup-team.sh#L507-L516), [Claude 공식 세션 메시지 문서](https://code.claude.com/docs/en/cross-session-messaging) |
| Codex App Server | 공용 큐에서 수신이 계속 미확인되는 경우, 읽기 전용 Codex 역할 한 곳에 `stdio` JSON-RPC를 연결한다. `turn/start`의 응답, `turn/started`, `turn/completed`의 종료 상태를 큐에 매핑한다. | `say`의 역할 주소·수동 복귀, 기존 설정과 권한, 끊김 직후 재제출 여부를 별도로 검증해야 한다. 턴 종료 결과는 리뷰 승인과 별개의 사건이다. [Codex App Server](https://learn.chatgpt.com/docs/app-server) |
| Claude Agent Teams | Claude만으로 구성된 별도 작업에서 공유 작업 목록과 팀원 간 대화를 검토할 수 있다. | 실험 기능이며 세션 재개·작업 상태·종료 제약이 있다. 현재 혼합 역할 팀의 전환 비용이 커서 보류한다. [Claude Agent Teams](https://code.claude.com/docs/en/agent-teams#limitations) |

## 2. 플러그인과 스킬 설정

현재 `team/config.claude.sh`와 `team/config.codex.sh`가 역할별로 전체 플러그인 활성화와 선택 스킬 연결을 지정한다. 프로젝트 배분표는 기본값을 통째로 대체한다. Claude는 역할별 설정을 기동 시 주입하고, Codex는 역할 홈을 분리한 뒤 설치 캐시를 재사용한다. Codex의 캐시 탐색은 최신 버전 디렉터리를 택하며 Playwright MCP 설정은 `@latest`를 사용한다. 설치·링크·활성화·훅 신뢰는 각각 별도 상태여서 마켓플레이스의 설치 표지만으로 해당 파인에서 무엇이 동작하는지 알기 어렵다. [Claude 배분표](../team/config.claude.sh), [Codex 배분표](../team/config.codex.sh), [Codex 기동과 훅 신뢰](../setup-team.sh#L669-L705), [Playwright와 역할 설정](../setup-team.sh#L990-L1008)

### P1. 역할별 실제 적용과 갱신 차이를 확인한다

- **`team doctor`의 역할별 보기**를 제안한다. 예를 들어 `team doctor --role code-reviewer`에서 `요청된 항목 → 찾은 원본·버전 → 링크/활성화 → 훅 관측·신뢰`를 확인한다. 저장소 기본 배분표를 읽었는지 프로젝트가 교체했는지도 표시한다. 정적 설정으로 확인한 값과 실제 파인에서 관측한 값을 구분한다. 지원되는 Codex CLI에서는 역할별 `CODEX_HOME`의 `codex plugin list --json`을 참고하고, 링크 및 생성 설정과 대조한다. Claude는 생성된 설정과 링크, 공식 `/skills`·`/plugin` 화면을 대조한다. 이 조회는 설치나 갱신을 호출하지 않는다. [Codex 플러그인 CLI](https://learn.chatgpt.com/docs/cli/reference#codex-plugin), [Claude 스킬 관리](https://code.claude.com/docs/en/skills#override-skill-visibility-from-settings)
- **첫 조정 후보는 Claude `serena`의 전 역할 배정**이다. `team-lead`와 `uiux-designer`의 기본 활성화를 줄이는 안을 먼저 검토하고, 설계·구현·리뷰 역할의 심볼 탐색과 화면 역할의 브라우저 기능을 기존 도구로 확인한다. `superpowers`와 gstack은 현재처럼 필요한 스킬만 노출한다. Claude `skillOverrides`는 지원 범위에서 표시·호출을 좁히는 데 쓰고, Codex `[[skills.config]]`는 중복 로컬 스킬을 비활성화하는 데 쓴다. 저장소 소유 스킬 중 운영자가 시작할 절차는 Claude `disable-model-invocation` 또는 Codex `agents/openai.yaml`의 `allow_implicit_invocation: false`를 검토한다. 플러그인 훅·MCP 서버는 스킬 표시와 별개로 확인한다. 과거 토큰 수치는 후보 선정 근거다. 현재 Claude의 MCP Tool Search는 지원 조건에서 도구 정의를 지연 로딩하므로 그 수치를 현행 절감량으로 옮기기 어렵다. [기존 스킬 배분 근거](guides/skill-allocation.md#역할별-플러그인-활성화-claude), [Claude MCP Tool Search](https://code.claude.com/docs/en/mcp#configure-tool-search), [Claude 스킬](https://code.claude.com/docs/en/skills), [Codex 스킬 정책](https://learn.chatgpt.com/docs/build-skills)
- **갱신 범위를 두 가지로 제한한다.** 우선 Playwright MCP의 확인된 버전과 gstack의 확인된 커밋을 기록하고, 다음 갱신 후보는 별도 설치본에서 역할별 스킬·훅·브라우저 검증을 거친 후 채택한다. 전체 마켓플레이스 잠금 파일부터 만들 필요는 없다. Codex는 훅 정의 신뢰와 변경된 번들 스크립트 재검토를 확인한다. 브라우저 QA는 이전의 검증된 버전으로 되돌릴 수 있어야 한다. [gstack 설치 경로](../setup-team.sh#L1148-L1174), [Codex 훅 신뢰](https://learn.chatgpt.com/docs/hooks#review-and-trust-hooks)

일상에서는 스킬이 보이지 않을 때 역할 배분표와 설치 위치를 따로 뒤지는 대신 역할별 진단을 먼저 본다. 갱신 후 누락된 필수 스킬, 중복 MCP 서버, 미신뢰 종료 훅이 드러나야 한다. 검증에는 기존 공급자별 플러그인 테스트와 역할별 로컬 설정 픽스처를 쓴다. 각 역할에서 설계, 구현 검증, 화면 QA, 리뷰에 필요한 기능을 승인 기준으로 삼는다.

## 3. 역할별 지시와 보고 흐름

[team-lead의 수신 표](../team/roles/team-lead.md#보고-수신-체계), [code-reviewer의 경로 표](../team/roles/code-reviewer.md#보고-경로), [architect의 판정 절차](../team/roles/architect.md#판단완료-보고)와 작성자 지침에 같은 업무를 설명하는 부분이 있다. 현재 Stop 훅은 해당 턴에 `say`로 무엇인가 전송하면 보고한 것으로 취급한다. 진행 질문이나 옆 역할에 보낸 알림도 완료 인계와 같은 마커를 남기므로, team-lead가 누락을 판별할 때 추가 확인이 필요할 수 있다. [보고 마커 동작](guides/pane-messaging.md#보고-마커와-종료-신호)

### P0. 인계의 원본과 보고 형식을 통일한다

- **공통 역할 인계 표**를 `team/` 아래 한 문서에 두고, 기존 `role_prompt_content`로 각 역할에 필요한 행과 현재 팀에서 사용 가능한 수신자만 제공한다. 역할별 문서는 직무·전문 판단·필수 스킬을 다룬다. 없는 역할이 필요한 판정은 team-lead에게 재배정을 요청한다. 지시 원본이 커지면 긴 작업 내용은 기존 계획·증거 파일로 연결한다. [역할 지침 생성](../setup-team.sh#L408-L430)
- **지시와 결과의 필수 필드**를 `작업 ID`, `요청 또는 판정`, `다음 수신자`, `계획·검증 경로`로 맞춘다. 진행 질문, 차단, 인계 완료, 리뷰 판정을 구별한다. `Stop`은 턴이 끝났다는 사건을 기록한다. 미보고 알림 억제는 그 작업에서 기대한 수신자에게 유효한 인계가 등록됐는지로 판정하고, 큐에서 실패하면 다시 조치가 필요한 상태를 드러낸다. 질문이나 참고 알림만 보낸 턴은 완료로 계산하지 않는다.
- **승인과 전달을 구별한다.** code-reviewer의 명시적 `Result: approved`, 검증 결과와 승인 대상 변경을 근거로 삼는다. `Stop`, `TeammateIdle`, 작업 완료 훅은 신호 전달에 활용할 수 있으며 형상 변경 뒤의 재승인과 UI/UX 검수는 기존 역할 규칙에 따른다. Claude `TaskCompleted`와 Codex `Stop`을 혼합 팀의 자동 승인으로 연결하는 안은 범위에서 보류한다. [커밋 게이트](../team/roles/team-lead.md#커밋-게이트), [Claude 훅](https://code.claude.com/docs/en/hooks#taskcompleted), [Codex 훅](https://learn.chatgpt.com/docs/hooks)

| 상황 | 일상에서의 다음 행동 |
| --- | --- |
| 계획에 따른 백엔드 구현 | 작성자가 `작업 ID·Plan·Tests`를 architect에게 전달한다. architect의 완료조건 판정 뒤 team-lead가 code-reviewer를 배정한다. |
| 화면 변경 | `uiux-designer 명세 → frontend-developer 구현 → uiux-designer 검수 → 해당 시 architect 완료 판정 → code-reviewer`로 진행한다. 화면 증거 경로를 같은 작업 ID로 이어간다. |
| 리뷰 수정 요청 | 코드 품질은 code-reviewer가 작성자에게 바로 전달한다. 설계 판단은 architect에게 보내고 architect가 판단을 회신·보고한다. |
| 차단·범위 변경·최종 승인 | 책임자가 근거와 함께 team-lead에게 한 번 보고한다. 참고 알림이나 전달 사실의 사본은 별도 보고 항목으로 추가하지 않는다. |

예를 들어 backend-developer는 `[backend-developer] Task: 47. Result: implemented. Plan: docs/…. Tests: pass.`를 architect에게 보내고, code-reviewer는 실제 승인과 검증을 마쳤을 때 `[code-reviewer] Task: 47. Result: approved. Tests: pass.`를 team-lead에게 보낸다. 픽스처는 정상 인계, 담당 역할 부재, 질문만 한 턴, 큐 등록 후 전달 실패, UI 검수 누락, 코드 변경 후 재승인 경로를 확인한다.

## team-lead 결정 사항

| 선택 | 권고안과 대안의 차이 |
| --- | --- |
| 세션 전달을 어디서 관리할지 | **혼합 `say` 큐와 공급자별 생명주기 훅을 우선**한다. 공급자별 전달을 쪼개면 네이티브 기능을 빨리 쓸 수 있으나 유휴 정책과 재시도 의미가 달라진다. 구조화 전송은 특정 역할에 한해 효과를 검증할 수 있고 역할별 설정 호환 비용이 든다. |
| 플러그인 변경 범위 | **현재 배분의 실제 적용을 드러내고 한 후보씩 조정**한다. 전체를 자체 팀 플러그인으로 묶으면 배포 단위가 단순해질 수 있으나 훅 신뢰, 공급자별 구성요소, 업그레이드 책임을 새로 관리해야 한다. [Claude 마켓플레이스](https://code.claude.com/docs/en/plugins/create-marketplace), [Codex 플러그인](https://learn.chatgpt.com/docs/build-plugins) |
| 역할 흐름의 자동화 수준 | **공통 인계 표와 명시적인 결과**를 우선한다. 중앙 태스크 스케줄러가 다음 담당자를 배정하는 안은 역할 부재, 재작업, 설계 분쟁과 승인 무효화 규칙을 실행 코드로 관리해야 한다. |
