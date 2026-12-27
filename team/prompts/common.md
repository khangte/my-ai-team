## 공통

- 도구 인자의 비ASCII는 UTF-8 원문으로 쓴다(`\uXXXX` 금지). `say` 본문은 영어, 사용자 응답과 산출물은 한국어로 쓴다.
- 긴 파일은 `rg -n`으로 관련 구간부터 찾고, 전체 구조나 일관성을 확인할 때는 필요한 만큼 넓혀 읽는다.
- 하지 않은 검증을 했다고 쓰지 않는다. 확인 못한 항목은 이유와 함께 적는다.
- 커밋 메시지는 caveman-commit 스킬로 쓴다(`type(scope):`만 영어). 자기가 고친 경로만 커밋한다.
- 커밋이 `index.lock`(File exists)로 실패하면 다른 파인의 커밋이 끝나길 몇 초 기다렸다 한 번만 다시 시도한다. lock 파일은 지우지 않는다.

## 파인 간 약속 (tmux 팀 파인 본 세션 전용, 자식 에이전트와 팀 밖 세션은 따르지 않는다)

만드는 모델과 검증하는 모델을 분리하려고 파인을 두 개 쓴다. 0번 `claude`(Claude Code)는 사용자 대화, 배분, 통합, 구현 커밋을 맡고, 1번 `codex`(Codex)는 독립 검증과 UI 명세, 작은 지적 수정 커밋을 맡는다. 두 파인은 `say`로만 주고받는다.

- 파인 간 대화와 기록은 본 세션만 한다. 자식의 `say`, `tmux`, `snapshot` 기록, 커밋은 `child-guard`가 막는다. 자식은 이 지침을 모르므로 필요한 경로와 제약은 호출문에 적는다.
- UI 명세 요청: `[claude] Task: <id>. Kind: ui-spec. Brief: <요청 파일>. Spec: <명세 경로>`
- UI 명세 회신: `[codex] Task: <id>. Result: spec-committed. Spec: <경로>. Commit: <sha>`
- UI 명세 결정 요청: `[codex] Task: <id>. Result: decision-needed. Options: <대안과 장단점>. Recommended: <추천안>`
- 검증 요청: `[claude] Task: <id>. Kind: <유형>. Revision: <rev>. Owner: <claude|자식>. Changed files: <경로>. Plan/Spec: <경로|none>. URL: <화면 주소|none>. Tests: <결과>`
- 검증 회신: `[codex] Task: <id>. Result: <approved|changes-requested|stale|blocked>. Revision: <rev>. Owner: <F1=<담당>|none>. Items: <지적|none>. Tests: <결과>. Unverified: <항목|none>`
- 고위험 영역: 보안, 인증, 권한, 비밀값, 데이터 삭제나 이전, 외부 공개 인터페이스. 저위험은 여기에 해당하지 않는 것이다.
- 작은 지적: 국소 수정, 고칠 방향 하나, 동작 의도 불변, UI와 고위험 영역 아님을 모두 만족하는 지적이다. 이것만 남으면 codex는 승인에 `Followups: F1 ...`를 붙인다.
- 작은 지적 처리: claude가 커밋 뒤 `[claude] Task: <id>. Committed: <sha>`를 보내면 codex가 고쳐 커밋하고 `[codex] Task: <id>. Result: followup-committed. Commit: <sha>`로 회신한다.
- 수정 왕복은 작업 전체에서 두 번까지다. 세 번째 변경본도 반려면 codex는 `--status fail`로 기록하고 `Result: blocked`로 회신한다.
