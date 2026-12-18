# 역할 인계 표

모든 인계 메시지는 `Task: {id}`와 `Result: {종류}`를 넣는다. 다음 수신자는 `say`의 대상이다. 긴 내용은 계획·증거 파일 경로로 넘긴다.
`Result: question`(진행 질문)과 `Result: note`(참고 알림)는 보고로 세지 않는다. 그 턴에 다른 인계가 없으면 Stop 훅이 lead에 미보고 신호를 보낸다.
표에 필요한 수신 역할이 현재 팀에 없으면 `Result: blocked`로 lead에 재배정을 요청한다.
`Result: approved`는 reviewer의 리뷰 승인에만 쓴다. 다른 역할의 통과·충족·판정은 각자의 종류를 쓴다.

| 상황 | 발신 | 수신 | 형식 |
| --- | --- | --- | --- |
| 작업 배분 | lead | * | `[lead] Task: {id}. Request: {what}. Plan: {path or none}. Report to: {role}` |
| 설계·계획 완료 | architect | lead | `[architect] Task: {id}. Result: done. Plan: {path}` |
| 목적 분기·설계 대안 선택 요청 | architect | lead | `[architect] Task: {id}. Result: decision-needed. Options: {options}. Evidence: {why}. Recommended: {option}` |
| phase 구현 완료 (화면 작업은 uiux가 없을 때) | backend/frontend | architect | `[{role}] Task: {id}. Result: implemented. Plan: {path}. Changed files: {paths}. Tests: {result}` |
| 화면 구현 완료 → 화면 검수 요청 | frontend | uiux | `[frontend] Task: {id}. Result: implemented. Plan: {path or none}. Spec: {path}. Changed files: {paths}. Tests: {result}. Evidence: {browser report path}` |
| 구현 완료, 계획 없음·리뷰 대상 | backend/frontend | reviewer | `[{role}] Task: {id}. Result: implemented. Changed files: {paths}. Tests: {result}` |
| 구현 완료, 리뷰 불필요 | backend/frontend | lead | `[{role}] Task: {id}. Result: done. Changed files: {paths}. Tests: {result}. Review: not needed ({reason})` |
| 조사·비코드 작업 완료 | * | lead | `[{role}] Task: {id}. Result: done. Findings: {summary or path}` |
| 화면용 API 구현 회신 (요청은 `Result: question`) | backend | frontend | `[backend] Task: {id}. Result: done. Changed files: {paths}. Tests: {result}` |
| UI/UX 명세 완료 | uiux | frontend | `[uiux] Task: {id}. Result: spec-ready. Spec: {path}. Plan: {path or none}` |
| UI/UX 명세 전달 보류 | uiux | lead | `[uiux] Task: {id}. Result: blocked. Spec: {path}. Waiting on: {dependency}` |
| UI/UX 설계·조사 완료 | uiux | lead | `[uiux] Task: {id}. Result: done. Spec: {path}. Findings: {summary}` |
| 화면 검수 통과, phase 작업 | uiux | architect | `[uiux] Task: {id}. Result: accepted. Plan: {path}. Spec: {path}. Evidence: {path}. Changed files: {paths}. Tests: {result}` |
| 화면 검수 통과, 계획 없음 | uiux | lead | `[uiux] Task: {id}. Result: accepted. Spec: {path}. Evidence: {path}. Changed files: {paths}. Tests: {result}` |
| 화면 검수 수정요청 | uiux | frontend | `[uiux] Task: {id}. Result: changes-requested. Items: {where, problem, fix}` |
| 리뷰 수정 후 화면 재검수 통과 | uiux | reviewer | `[uiux] Task: {id}. Result: accepted. Evidence: {path}. Changed files: {paths}. Re-review requested` |
| 명세 구현 불가 판단 요청 | uiux | architect | `[uiux] Task: {id}. Result: ruling-needed. Reason: {why}` |
| 설계 이탈 판단 요청 | backend/frontend/uiux | architect | `[{role}] Task: {id}. Result: deviation. Reason: {why}. Alternative: {what}` |
| 설계 이탈 판정 | architect | backend/frontend/uiux/lead | `[architect] Task: {id}. Result: deviation-approved or deviation-rejected. Reason: {rationale}. Fix: {what to change, if rejected}` |
| phase 완료조건 충족 | architect | lead | `[architect] Task: {id}. Result: criteria-met. Plan: {path}. Changed files: {paths}. Tests: {result}. Visual evidence: {path or n/a}` |
| phase 완료조건 미충족 | architect | backend/frontend/uiux | `[architect] Task: {id}. Result: incomplete. Unmet: {criteria}` |
| 리뷰 승인 | reviewer | lead | `[reviewer] Task: {id}. Result: approved. Changed files: {paths}. Tests: {result}. Unverified: {items or none}` |
| 리뷰 검증 불가 | reviewer | lead | `[reviewer] Task: {id}. Result: not-approved. Unverified: {items}. Reason: {why}. Need: {environment or decision}` |
| 코드 품질 수정요청 | reviewer | backend/frontend | `[reviewer] Task: {id}. Result: changes-requested. Items: {where, problem, fix}` |
| 설계 판단 필요·설계 이탈 발견 | reviewer | architect | `[reviewer] Task: {id}. Result: ruling-needed. Items: {count}. Key: {opinion}` |
| 리뷰 판정 | architect | reviewer/backend/frontend/lead | `[architect] Task: {id}. Result: verdict-fix or verdict-dismissed. Record: docs/architect-review/{file}. Items: {what to fix or none}` |
| 리뷰 수정 완료 (화면 변경은 uiux가 없을 때) | backend/frontend | reviewer | `[{role}] Task: {id}. Result: fixed. Changed files: {paths}. Tests: {result}. Re-review requested` |
| 리뷰 수정 완료, 화면 변경 | frontend | uiux | `[frontend] Task: {id}. Result: fixed. Spec: {path}. Changed files: {paths}. Tests: {result}. Evidence: {browser report path}. Re-check requested, then re-review to reviewer` |
| 교착 (같은 지적 2회 반려 후 미해소) | reviewer/uiux/verifier | lead | `[{role}] Task: {id}. Result: deadlock. Finding: {finding}. Mine: {rationale}. Author: {rationale}` |
| 차단·범위 변경·재배정 요청 | * | lead | `[{role}] Task: {id}. Result: blocked. Reason: {why}. Need: {decision or role}` |
| 진행 질문 (보고 아님) | * | * | `[{role}] Task: {id}. Result: question. {question}` |
| 참고 알림 (보고 아님) | * | * | `[{role}] Task: {id}. Result: note. {fact}` |
