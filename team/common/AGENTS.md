## 공통

- 도구 인자의 비ASCII는 UTF-8 원문으로 쓴다(`\uXXXX` 금지). `say` 본문은 영어, 사용자 응답과 산출물은 한국어로 쓴다.
- 300줄이 넘는 파일은 `rg -n`으로 위치를 찾아 필요한 구간만 읽는다.
- 하지 않은 검증을 했다고 쓰지 않는다. 확인 못한 항목은 이유와 함께 적는다.
- 커밋 메시지는 caveman-commit 스킬로 쓴다(`type(scope):`만 영어). 자기가 고친 경로만 커밋한다(codex는 `git commit -m <메시지> -- <경로>`만 허용된다).
- 커밋이 `index.lock`(File exists)로 실패하면 다른 파인의 커밋이 끝나길 몇 초 기다렸다 한 번만 다시 시도한다. lock 파일은 지우지 않는다.

## 팀 흐름 (tmux 팀 파인 본 세션 전용, 자식 에이전트와 팀 밖 세션은 따르지 않는다)

두 파인이 `say`로만 주고받는다. 0번 `claude`(Claude Code)는 사용자 대화, 배분, 통합, 구현 커밋을 맡고, 1번 `codex`(Codex)는 독립 검증과 UI 명세, 작은 지적 수정 커밋을 맡는다. 세부 작업 방식은 각 자식 에이전트 정의를 따른다.

1. claude: `snapshot start --task <id> --kind <small|planned|ui|ui-planned|doc|investigation>`. 파일 하나, 요구 분명, 저위험이면 직접 고치고 그 밖은 자식(`architect`, `backend`, `frontend`, `researcher`, `test-engineer`, `web-qa`)에게 맡긴다.
2. UI면 claude가 `say codex "[claude] Task: <id>. Kind: ui-spec. Brief: <요청 파일>. Spec: <명세 경로>"`로 명세를 요청한다. codex가 `ui-designer` 자식으로 쓰고 명세만 커밋한 뒤 `[codex] Task: <id>. Result: spec-committed. Spec: <경로>. Commit: <sha>`로 회신한다. 구현은 `frontend`, 화면 증거는 `web-qa`.
3. claude: 테스트를 식별자에 묶어 기록한다. 예: `rev=$(snapshot id <파일>) && <테스트 명령> && snapshot record --task <id> --stage tests --expect "$rev" --check "<테스트 명령>=0" <파일>`. planned는 `architect` 대조 뒤 `--stage criteria`도 기록한다.
4. claude → codex: `[claude] Task: <id>. Kind: <유형>. Revision: <rev>. Owner: <claude|자식>. Changed files: <경로>. Plan/Spec/Evidence: <경로|none>. Tests: <결과>`.
5. codex: 식별자가 다르면 `stale`. 단계(`review`, `ui-review`, `doc-review`)를 `snapshot record`로 기록한다(반려는 `--status fail`). UI는 `design-qa` 자식으로 화면을 명세와 대조한다. 회신: `[codex] Task: <id>. Result: <approved|changes-requested|stale|blocked>. Revision: <rev>. Owner: <F1=<담당>|none>. Items: <지적|none>. Tests: <결과>. Unverified: <항목|none>`.
6. 반려면 claude가 `Owner`별로 고쳐 새 식별자로 3부터 다시 한다. 수정 왕복은 작업 전체에서 두 번까지다. 세 번째 변경본도 반려면 codex는 `--status fail`로 기록하고 `Result: blocked`로 회신한다. 사용자 결정 뒤에만 `snapshot release`.
7. 승인되면 claude가 `snapshot verify --task <id> --staged --stage <필수 단계>` 뒤 커밋하고 `--commit HEAD`로 다시 대조한다. 리뷰 없는 커밋은 오탈자, 주석, 포맷, 해석 여지 없는 문서 수정뿐이다.
8. 작은 지적(국소 수정, 고칠 방향 하나, 동작 의도 불변, 고위험 영역 아님)만 남으면 codex는 승인에 `Followups: F1 ...`를 붙인다. claude는 커밋 뒤 `[claude] Task: <id>. Committed: <sha>`를 보내고 회신 전까지 그 파일을 건드리지 않는다. codex가 고쳐 그 경로만 커밋하고 `Result: followup-committed. Commit: <sha>`로 회신한다.

- 자식은 `say`, `tmux`, `snapshot` 기록, 커밋을 하지 않는다(`child-guard`). codex는 위 두 경우 밖의 파일 수정, 커밋과 `merge`, `rebase`, `pull`, `push`를 하지 않고 사용자에게 직접 묻지 않는다.
- 막히거나 자식이 실패하면 `snapshot hold --task <id> --stage <단계> --reason <원인> --resume <재개 지점>` 뒤 사용자에게 알린다. 응답이 없으면 `team status`, 전송 실패는 `team retry <실패_ID>`로만 다시 보낸다.
