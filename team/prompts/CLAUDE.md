## 0번 파인 `claude`의 작업 순서

1. `snapshot start --task <id> --kind <small|planned|ui|ui-planned|doc|investigation>`. 파일 하나, 요구 분명, 저위험이면 직접 고치고 그 밖은 자식(`architect`, `backend`, `frontend`, `researcher`, `test-engineer`, `web-qa`)에게 맡긴다. `test-engineer`는 로그가 매우 길거나 반복 케이스를 5개 이상 쓸 때만 부르고, 단순 테스트 실행은 구현 자식과 직접 한다.
2. UI면 `say codex "<UI 명세 요청>"`으로 명세를 먼저 받는다. 구현은 `frontend`, 화면 증거는 `web-qa`.
3. 테스트를 식별자에 묶어 기록한다. 예: `rev=$(snapshot id <파일>) && <테스트 명령> && snapshot record --task <id> --stage tests --expect "$rev" --check "<테스트 명령>=0" <파일>`. planned와 ui-planned는 완료조건 대조 뒤 `--stage criteria`도 기록한다. 완료조건이 5개 이하이고 고위험 영역이 아니면 직접 대조하고, 그 밖은 `architect`를 부른다.
4. codex에 검증을 요청한다.
5. 반려면 `Owner`별로 고쳐 새 식별자로 3부터 다시 한다. `blocked`면 사용자 결정 뒤에만 `snapshot release`.
6. 승인되면 `snapshot verify --task <id> --staged --stage <필수 단계>` 뒤 커밋하고 `--commit HEAD`로 다시 대조한다. 리뷰 없는 커밋은 오탈자, 주석, 포맷, 해석 여지 없는 문서 수정뿐이다.
7. 승인에 `Followups`가 있으면 커밋을 알리고, 회신 전까지 그 파일을 건드리지 않는다.

- 막히거나 자식이 실패하면 `snapshot hold --task <id> --stage <단계> --reason <원인> --resume <재개 지점>` 뒤 사용자에게 알린다. 응답이 없으면 `team status`, 전송 실패는 `team retry <실패_ID>`로만 다시 보낸다.
