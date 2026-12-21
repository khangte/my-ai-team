# 역할 인계 표

모든 인계 메시지는 `Task: {id}`와 `Result: {종류}`를 넣는다. 다음 수신자는 `say`의 대상이다. 긴 내용은 계획·증거 파일 경로로 넘긴다.
`Result: question`(진행 질문)과 `Result: note`(참고 알림)는 보고로 세지 않는다. 그 턴에 다른 인계가 없으면 Stop 훅이 team-lead에 미보고 신호를 보낸다. 단, 받은 요청이 `Result: note`뿐인 턴은 미보고 신호 없이 원장(`team-busy/events.jsonl`)에 종료만 남긴다. 알림을 받고 할 일이 생겼으면 `Result: blocked`나 해당 인계로 보고한다.
표에 필요한 수신 역할이 현재 팀에 없으면 `Result: blocked`로 team-lead에 재배정을 요청한다.
`Result: approved`는 code-reviewer의 리뷰 승인에만 쓴다. 다른 역할의 통과·충족·판정은 각자의 종류를 쓴다.
지적에는 Task 안에서 고유한 ID(`F1`, `F2`...)를 붙이고 재지적과 수정 보고에서 같은 ID를 쓴다. `team tasks`가 원장에서 Task 전체 경과 시간과 지적 ID별 수정요청 횟수를 따로 집계한다. 같은 ID를 여러 작성자에게 보냈으면 합계 아래 작성자별로 나눠 보여 주고, 교착 기준(2회)은 작성자별로 판정한다.
`Revision: {id}`는 `snapshot record`가 출력한 변경본 식별자다. 리뷰 승인, 화면 검수 통과, 완료조건 충족은 이 값으로 같은 변경본을 가리키고, team-lead는 커밋 전에 `snapshot verify --task {id} --staged --stage {요구 단계}...`로, 커밋 직후 `--commit HEAD`로 대조한다. 판정을 기록하는 역할은 검증을 시작할 때 `snapshot id`로 받은 식별자를 `--expect`로 넘긴다.

| 상황 | 발신 | 수신 | 형식 |
| --- | --- | --- | --- |
| 작업 배분 | team-lead | * | `[team-lead] Task: {id}. Request: {what}. Plan: {path or none}. Report to: {role}` |
| 설계·계획 완료 | architect | team-lead | `[architect] Task: {id}. Result: done. Plan: {path}` |
| 목적 분기·설계 대안 선택 요청 | architect | team-lead | `[architect] Task: {id}. Result: decision-needed. Options: {options}. Evidence: {why}. Recommended: {option}` |
| phase 구현 완료 (화면 작업은 uiux-designer가 없을 때) | backend-developer/frontend-developer | architect | `[{role}] Task: {id}. Result: implemented. Plan: {path}. Changed files: {paths}. Tests: {result}` |
| 화면 구현 완료 → 화면 검수 요청 | frontend-developer | uiux-designer | `[frontend-developer] Task: {id}. Result: implemented. Plan: {path or none}. Spec: {path}. Changed files: {paths}. Tests: {result}. Evidence: {browser report path}` |
| 구현 완료, 계획 없음·리뷰 대상 | backend-developer/frontend-developer | code-reviewer | `[{role}] Task: {id}. Result: implemented. Changed files: {paths}. Tests: {result}` |
| 구현 완료, 리뷰 불필요 | backend-developer/frontend-developer | team-lead | `[{role}] Task: {id}. Result: done. Changed files: {paths}. Tests: {result}. Review: not needed ({reason})` |
| 조사·비코드 작업 완료 | * | team-lead | `[{role}] Task: {id}. Result: done. Findings: {summary or path}` |
| 화면용 API 구현 회신 (요청은 `Result: question`) | backend-developer | frontend-developer | `[backend-developer] Task: {id}. Result: done. Changed files: {paths}. Tests: {result}` |
| UI/UX 명세 완료 | uiux-designer | frontend-developer | `[uiux-designer] Task: {id}. Result: spec-ready. Spec: {path}. Plan: {path or none}` |
| UI/UX 명세 전달 보류 | uiux-designer | team-lead | `[uiux-designer] Task: {id}. Result: blocked. Spec: {path}. Waiting on: {dependency}` |
| UI/UX 설계·조사 완료 | uiux-designer | team-lead | `[uiux-designer] Task: {id}. Result: done. Spec: {path}. Findings: {summary}` |
| 화면 검수 통과, phase 작업 | uiux-designer | architect | `[uiux-designer] Task: {id}. Result: accepted. Plan: {path}. Spec: {path}. Evidence: {path}. Changed files: {paths}. Tests: {result}. Revision: {id}` |
| 화면 검수 통과, 계획 없음 | uiux-designer | team-lead | `[uiux-designer] Task: {id}. Result: accepted. Spec: {path}. Evidence: {path}. Changed files: {paths}. Tests: {result}. Revision: {id}` |
| 화면 검수 수정요청 | uiux-designer | frontend-developer | `[uiux-designer] Task: {id}. Result: changes-requested. Items: {F1: where, problem, fix; F2: ...}` |
| 리뷰 수정 후 화면 재검수 통과 | uiux-designer | code-reviewer | `[uiux-designer] Task: {id}. Result: accepted. Evidence: {path}. Changed files: {paths}. Revision: {id}. Re-review requested` |
| 명세 구현 불가 판단 요청 | uiux-designer | architect | `[uiux-designer] Task: {id}. Result: ruling-needed. Reason: {why}` |
| 설계 이탈 판단 요청 | backend-developer/frontend-developer/uiux-designer | architect | `[{role}] Task: {id}. Result: deviation. Reason: {why}. Alternative: {what}` |
| 설계 이탈 판정 | architect | backend-developer/frontend-developer/uiux-designer/team-lead | `[architect] Task: {id}. Result: deviation-approved or deviation-rejected. Reason: {rationale}. Fix: {what to change, if rejected}` |
| phase 완료조건 충족 | architect | team-lead | `[architect] Task: {id}. Result: criteria-met. Plan: {path}. Changed files: {paths}. Tests: {result}. Visual evidence: {path or n/a}. Revision: {id}` |
| phase 완료조건 미충족 | architect | backend-developer/frontend-developer/uiux-designer | `[architect] Task: {id}. Result: incomplete. Unmet: {criteria}` |
| 리뷰 승인 | code-reviewer | team-lead | `[code-reviewer] Task: {id}. Result: approved. Changed files: {paths}. Tests: {result}. Revision: {id}. Unverified: {items or none}` |
| 리뷰 검증 불가 | code-reviewer | team-lead | `[code-reviewer] Task: {id}. Result: not-approved. Unverified: {items}. Reason: {why}. Need: {environment or decision}` |
| 코드 품질 수정요청 | code-reviewer | backend-developer/frontend-developer | `[code-reviewer] Task: {id}. Result: changes-requested. Items: {F1: where, problem, fix; F2: ...}` |
| 설계 판단 필요·설계 이탈 발견 | code-reviewer | architect | `[code-reviewer] Task: {id}. Result: ruling-needed. Items: {count}. Key: {opinion}` |
| 리뷰 판정 | architect | code-reviewer/backend-developer/frontend-developer/team-lead | `[architect] Task: {id}. Result: verdict-fix or verdict-dismissed. Record: docs/architect-review/{file}. Items: {what to fix or none}` |
| 리뷰 수정 완료 (화면 변경은 uiux-designer가 없을 때) | backend-developer/frontend-developer | code-reviewer | `[{role}] Task: {id}. Result: fixed. Fixed: {F1, F2}. Changed files: {paths}. Tests: {result}. Re-review requested` |
| 리뷰 수정 완료, 화면 변경 | frontend-developer | uiux-designer | `[frontend-developer] Task: {id}. Result: fixed. Fixed: {F1, F2}. Spec: {path}. Changed files: {paths}. Tests: {result}. Evidence: {browser report path}. Re-check requested, then re-review to code-reviewer` |
| 교착 (같은 지적 2회 반려 후 미해소) | code-reviewer/uiux-designer/doc-verifier | team-lead | `[{role}] Task: {id}. Result: deadlock. Finding: {F1}. Mine: {rationale}. Author: {rationale}` |
| 차단·범위 변경·재배정 요청 | * | team-lead | `[{role}] Task: {id}. Result: blocked. Reason: {why}. Need: {decision or role}` |
| 문서 검증 요청 | tech-writer | doc-verifier/code-reviewer | `[tech-writer] Task: {id}. Result: verify-requested. QA: {path}. Todo: {path or none}. Unverified: {items or none}. Revision: {id}` |
| 문서 수정요청 | doc-verifier/code-reviewer | tech-writer | `[{role}] Task: {id}. Result: changes-requested. Items: {F1: Qn, problem, evidence, fix; ...}` |
| 문서 수정요청 (tech-writer가 없을 때) | doc-verifier | team-lead | `[doc-verifier] Task: {id}. Result: changes-requested. Items: {F1: Qn, problem, evidence, fix; ...}` |
| 문서 수정 후 재검증 요청 | tech-writer | doc-verifier/code-reviewer | `[tech-writer] Task: {id}. Result: fixed. Fixed: {F1, F2}. QA: {path}. Revision: {id}. Re-verify requested` |
| 문서 검증 통과 | doc-verifier/code-reviewer | team-lead | `[{role}] Task: {id}. Result: verified. QA: {path}. Todo: {path or none}. Checked: {count}. Unverified: {items or none}. Revision: {id}` |
| 진행 질문 (보고 아님) | * | * | `[{role}] Task: {id}. Result: question. {question}` |
| 참고 알림 (보고 아님) | * | * | `[{role}] Task: {id}. Result: note. {fact}` |
