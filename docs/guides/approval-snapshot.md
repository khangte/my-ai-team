# 승인 스냅샷

리뷰 승인, 화면 검수, 완료조건 판정이 실제로 검증한 변경본을 가리키게 하고, 커밋 대상이 그 변경본과 같은지 코드로 대조한다.

## 변경본 식별자

`snapshot id [경로...]`는 기준 커밋(기본 `HEAD`)과 경로별 `모드 blob`의 sha256을 `sha256:<hex>`로 출력한다. blob은 `git add`와 같은 정규화(eol, clean 필터)를 거친 값이고, 실행 비트와 심볼릭 링크 대상도 포함한다. 삭제된 경로는 null이다.

- 경로는 `Changed files`처럼 저장소 루트 기준이다. 하위 디렉터리에서 실행해도 같은 파일을 가리킨다.
- 경로를 생략하면 기준 커밋 대비 변경 경로와 추적되지 않은 새 파일(.gitignore 제외)을 모두 쓴다. 같은 워킹트리의 다른 작업이 섞이지 않도록 판정에는 경로를 명시한다.
- 저장소 밖, `..`, `.git` 아래, 심볼릭 링크 디렉터리를 거치는 경로는 거부한다.

## 판정 기록

검증자는 검증을 시작할 때 `snapshot id <Changed files>`로 식별자를 받고, 끝나면 그 값을 `--expect`로 넘긴다.

```bash
snapshot record --task T-12 --stage review --expect sha256:... \
    --check "bash tests/say_test.sh=0" src/a.py tests/a_test.py
```

- 기록 시점의 내용이 `--expect`와 다르면 판정으로 쓰지 않고 종료 코드 1을 낸다. 늦게 도착한 이전 변경본의 판정은 `superseded`로 원장에만 남기고 대조에서 뺀다.
- 같은 단계, 변경본, 판정자, 상태의 재전송은 한 번만 반영한다. 같은 늦은 판정의 재전송도 한 번만 남긴다. 기록에는 판정자(`actor`, 실행한 tmux 파인의 `@role`), 파인 세대(`generation`, `pane_pid`), 회차(`round`, 같은 단계의 이전 반려 변경본 수 + 1)가 붙는다.
- 판정자는 `TMUX_PANE` 파인의 `pane_pid`가 기록하는 프로세스의 조상일 때만 그 파인의 `@role`이다. 다른 파인 ID로 바꿔 실행하거나, 재기동 전 세대에서 남은 프로세스가 늦게 기록하면 판정자는 `-`다.
- 같은 단계에서 반려(`fail`)된 변경본에는 그 뒤의 통과를 받지 않는다(이전 통과의 늦은 재전송 포함). 고친 새 변경본으로 다시 검증한다. 반려가 잘못이면 `hold` 뒤 사용자 결정으로 `release`한 다음에만 통과를 기록할 수 있다. `release` 뒤의 반려는 다시 통과를 막는다. 순서는 시각이 아니라 `release`가 남긴 원장 줄 수로 가르므로 같은 초 안이어도 같다.
- `start`, `hold`, `release`, `record`는 작업별 잠금(`<task>.lock`, flock) 안에서 읽고 쓴다. `status`, `verify`, `checks`는 공유 잠금으로 읽어 진행 중인 기록이 끝난 뒤의 원장을 본다. 동시 `start`의 필수 단계는 합집합으로 남고, 동시 재전송은 한 줄만 남는다.
- pass 판정에 종료 코드가 0이 아닌 `--check`가 있으면 기록하지 않는다. 수정요청은 `--status fail`로 기록한다.
- 팀 파인(`@role`이 있는 파인)에서 하는 작업의 `review`, `doc-review` 통과에는 `--check`가 하나 이상 있어야 하고, `ui-review` 통과에는 화면 증거 `--evidence`가 있어야 한다. 증거는 호스트가 있는 http(s) URL이거나 실제로 있는 로컬 일반 파일(디렉터리 제외, 절대 경로, 또는 현재 위치나 저장소 루트 기준 상대 경로, `#조각` 허용)이다.
- `snapshot checks --task T-12 <경로>`는 같은 변경본에 이미 기록된 검사(단계, 판정자, 명령, 종료 코드)를 보여 준다. `record --reuse-checks`는 같은 변경본의 `tests` 단계 검사를 `reused=<판정자>` 표시와 함께 이 판정에 붙인다. 같은 명령은 마지막 결과만 붙이므로 나중에 실패한 검사는 통과를 막는다. 재사용한 검사는 중복 참고 줄에서 뺀다.
- 같은 변경본에서 같은 명령 결과가 이미 있으면 stderr에 참고 줄을 남긴다. 증거 재수집 계측에 쓴다.
- 기록은 커밋되지 않도록 `git rev-parse --git-common-dir` 아래 `team-approvals/<task>.jsonl`에 덧붙인다.

단계 이름은 `review`, `ui-review`, `doc-review`(1번 파인 codex가 기록), `criteria`(0번 파인 claude가 완료조건을 직접 대조하거나 `architect` 대조를 받아 기록)를 쓴다. 인계 보고의 `Revision`에는 기록이 출력한 식별자를 적는다.

## 작업 유형과 보류

`snapshot start --task T-12 --kind <유형> [--budget <토큰>]`은 작업 유형별 필수 단계를 `team-approvals/<task>.task.json`에 고정한다. 다시 실행하면 단계를 더하기만 한다. `--budget`(1 이상)은 처음 준 값만 남고 `team usage T-12`가 이 값과 사용량을 비교한다.

| 유형 | 필수 단계 |
| --- | --- |
| `investigation` | 없음 |
| `trivial` | `tests` |
| `small` | `review` |
| `planned` | `criteria`, `review` |
| `ui` | `ui-review`, `review` |
| `ui-planned` | `criteria`, `ui-review`, `review` |
| `doc` | `doc-review` |

- 0번 파인은 시작 전에 변경 전체가 의미와 동작을 보존하는 저위험 오탈자, 주석, 포맷, 해석 여지 없는 문서 수정인지 판단한다. 이때만 `trivial`을 쓴다. UI 오탈자는 [직접 구현 조건](team.md)과 화면 확인도 적용한다. 도구는 변경의 의미를 자동 판별하지 않는다.
- `trivial`은 0번 파인이 변경본에 대해 실행한 검사를 `record --stage tests --check "명령=0"`로 기록하고 커밋 전후 `verify`에 `--stage tests`를 지정한다. 작업 범위가 커지면 같은 ID에 유형을 추가해 기존 단계와 추가 단계를 모두 검증한다.
- verify는 고정된 필수 단계를 호출자가 빼도 함께 대조하고, 지정 누락(`필수 단계 지정 누락`) 자체를 실패로 보고한다.
- 필수 단계는 `criteria`, `ui-review`, `review` 순서로 통과한다. 앞 단계가 같은 변경본으로 통과하기 전의 뒤 단계 통과는 기록하지 않는다. 유형을 나중에 늘려 앞 단계가 뒤에 기록됐으면 verify가 `통과보다 먼저 기록됨`으로 실패하고, 뒤 단계를 다시 기록해야 한다(이 재기록은 중복으로 버리지 않는다).
- `snapshot hold --task T-12 --reason <원인> [--stage <단계>] [--resume <재개 지점>]`은 작업을 보류한다. 보류 중에는 verify가 실패한다. `snapshot release --task T-12 --reason <결정>`은 사용자 결정 뒤에만 쓴다. `status`가 유형, 필수 단계, 보류 사유와 재개 지점, 대조에서 뺀 늦은 판정 수를 보여 준다.
- 팀 파인(`@role`이 있는 파인)에서 실행했거나 작업 기록에 `team` 표시가 있으면 추가 규칙을 적용한다. 팀 파인이 건드린 작업은 표시가 붙고 내려가지 않는다. 팀 파인 밖에서 처음 만든 작업은 이 규칙 없이 기록한다. `start` 없이는 기록과 verify가 실패한다. `start` 전의 `hold`는 작업 유형 기록이 아니다. `start`와 `release`는 claude 파인만, `hold`는 0번 파인(Claude)과 codex 파인만 한다. `review`, `ui-review`, `doc-review`는 codex 파인만, `criteria`는 claude 파인(직접 대조하거나 설계 자식의 대조 결과 사용)만 기록할 수 있다. 권한은 실행 파인의 `@role`로 정한다. 작업 전체에서 반려된 변경본이 셋이 되면(수정 왕복 두 번 뒤 다시 반려) 자동으로 보류한다.

## 커밋 대조

0번 파인(Claude)은 건마다 요구 단계를 명시한다.

```bash
snapshot verify --task T-12 --staged --stage review --stage ui-review --stage criteria
git commit ...
snapshot verify --task T-12 --commit HEAD --stage review --stage ui-review --stage criteria
```

- `--staged`는 인덱스를 `git write-tree`로 한 번에 고정해 대조하고, 대조 뒤 인덱스가 다시 바뀌었으면 실패한다. 승인 범위 밖 경로가 스테이징됐거나 HEAD가 기준 커밋에서 움직였어도 실패한다.
- `--commit`은 커밋된 트리와 부모를 대조한다. 스테이징과 커밋 사이의 변경을 잡는다.
- 요구 단계가 모두 pass이고 같은 식별자여야 통과한다. `snapshot status --task T-12`는 판정마다 지금 내용 기준으로 유효인지, 재검증이 필요한 보류인지 보여 준다.
- 커밋 뒤 대조가 실패하면 이후 작업을 멈추고, 커밋을 되돌리거나 이력을 고치지 않는다. 실제 커밋 SHA와 출력을 사용자에게 보고해 처리 방법을 결정받는다.
