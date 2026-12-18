# 11. 인계 표 누락 경로·필드와 혼합 상태 커밋 게이트

- 대상: orchestration-p0 Phase 2 (`team/handoffs.md`, 계획 `docs/superpowers/plans/2026-12-03-orchestration-p0.md` Task 2.1)
- 요청: code-reviewer `ruling-needed` 3건
- 판정: 3건 모두 수용. 계획서 표를 고쳤고 backend-developer가 `team/handoffs.md`에 다시 옮긴다.

## 1. 조사·비코드 작업의 완료 경로 누락 — 수정

기존 team-lead.md에는 「일반 완료 보고」와 「독립 조사」가 team-lead 직행 경로로 있었다. 새 표에는 `Changed files`가 필요한 「구현 완료, 리뷰 불필요」만 있어, 조사나 코드가 없는 작업의 결과를 보낼 행이 없다.
각 역할이 형식을 지어내거나 `note`로 보내면 Stop 훅이 미보고 신호를 낸다.

추가 행:

| 상황 | 발신 | 수신 | 형식 |
| --- | --- | --- | --- |
| 조사·비코드 작업 완료 | * | team-lead | `[{role}] Task: {id}. Result: done. Findings: {summary or path}` |

## 2. frontend-developer → uiux-designer 행의 Spec·Evidence 누락 — 수정

기존 frontend-developer.md는 두 메시지 모두 `Spec`(최초 요청)과 `Evidence`를 넘겼다. uiux-designer 검수 통과 행은 `Evidence`를 요구하므로, 앞 단계에서 빼면 uiux-designer가 증거를 다시 만들어야 한다. `Visual checks`는 `Evidence`로 바꾼다.

- 「화면 구현 완료 → 화면 검수 요청」: `… Plan: {path or none}. Spec: {path}. Changed files: {paths}. Tests: {result}. Evidence: {path}`
- 「리뷰 수정 완료, 화면 변경」: `… Result: fixed. Spec: {path}. Changed files: {paths}. Tests: {result}. Evidence: {path}. Re-check requested, then re-review to code-reviewer`

## 3. 혼합 상태의 커밋 게이트 — 운영 규칙으로 처리, 코드·지침 변경 없음

team-lead.md의 「같은 Task ID의 code-reviewer `Result: approved`」 조건은 맞다. 문제는 재기동 전 code-reviewer가 `Task:` 없이 승인을 보내는 과도기뿐이다.
과도기 예외를 team-lead.md에 영구 문구로 넣지 않는다. 계획서의 「재기동 후 확인」에 다음을 추가했다.

- Phase 2 반영 재기동은 모든 역할 파인을 한 번에 한다.
- team-lead만 먼저 재기동된 상태에서 `Task:` 없는 승인을 받으면 커밋하지 않고, code-reviewer에 같은 Task ID로 승인을 다시 보내게 한다.

근거: 게이트를 느슨하게 하는 문구는 과도기가 끝난 뒤에도 남는다. 재전송 요청 한 번이면 해소된다.
