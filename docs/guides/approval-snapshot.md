# 승인 스냅샷과 격리 실행기

리뷰 승인, 화면 검수, 완료조건 판정이 실제로 검증한 변경본을 가리키게 하고, 커밋 대상이 그 변경본과 같은지 코드로 대조한다. 격리 실행기는 같은 식별자 위에서 정해진 검사 명령을 모델 호출 없이 실행하는 선택 사용 파일럿이다.

## 변경본 식별자

`snapshot id [경로...]`는 기준 커밋(기본 `HEAD`)과 경로별 `모드 blob`의 sha256을 `sha256:<hex>`로 출력한다. blob은 `git add`와 같은 정규화(eol, clean 필터)를 거친 값이고, 실행 비트와 심볼릭 링크 대상도 포함한다. 삭제된 경로는 null이다.

- 경로는 `Changed files`처럼 저장소 루트 기준이다. 역할 작업 디렉터리(`.team/<역할>`)에서 실행해도 같은 파일을 가리킨다.
- 경로를 생략하면 기준 커밋 대비 변경 경로와 추적되지 않은 새 파일(.gitignore 제외)을 모두 쓴다. 같은 워킹트리의 다른 작업이 섞이지 않도록 판정에는 경로를 명시한다.
- 저장소 밖, `..`, `.git` 아래, 심볼릭 링크 디렉터리를 거치는 경로는 거부한다.

## 판정 기록

검증자는 검증을 시작할 때 `snapshot id <Changed files>`로 식별자를 받고, 끝나면 그 값을 `--expect`로 넘긴다.

```bash
snapshot record --task T-12 --stage review --role code-reviewer --expect sha256:... \
    --check "bash tests/say_test.sh=0" src/a.py tests/a_test.py
```

- 기록 시점의 내용이 `--expect`와 다르면 기록하지 않는다. 검증 중에 바뀐 내용에 판정을 붙이지 않는다.
- pass 판정에 종료 코드가 0이 아닌 `--check`가 있으면 기록하지 않는다. 수정요청은 `--status fail`로 기록한다.
- 같은 변경본에서 같은 명령 결과가 이미 있으면 stderr에 참고 줄을 남긴다. 증거 재수집 계측에 쓴다.
- 기록은 커밋되지 않도록 `git rev-parse --git-common-dir` 아래 `team-approvals/<task>.jsonl`에 덧붙인다.

단계 이름은 `review`(code-reviewer), `ui-review`(uiux-designer), `criteria`(architect), `doc-review`(doc-verifier)를 쓴다. 인계 보고의 `Revision`에는 기록이 출력한 식별자를 적는다.

## 커밋 대조

team-lead는 건마다 요구 단계를 명시한다.

```bash
snapshot verify --task T-12 --staged --stage review --stage ui-review --stage criteria
git commit ...
snapshot verify --task T-12 --commit HEAD --stage review --stage ui-review --stage criteria
```

- `--staged`는 인덱스를 `git write-tree`로 한 번에 고정해 대조하고, 대조 뒤 인덱스가 다시 바뀌었으면 실패한다. 승인 범위 밖 경로가 스테이징됐거나 HEAD가 기준 커밋에서 움직였어도 실패한다.
- `--commit`은 커밋된 트리와 부모를 대조한다. 스테이징과 커밋 사이의 변경을 잡는다.
- 요구 단계가 모두 pass이고 같은 식별자여야 통과한다. `snapshot status --task T-12`는 판정마다 지금 내용 기준으로 유효인지, 재검증이 필요한 보류인지 보여 준다.
- 커밋 뒤 대조가 실패하면 이후 작업을 멈추고, 커밋을 되돌리거나 이력을 고치지 않는다. 실제 커밋 SHA와 출력을 사용자에게 보고해 처리 방법을 결정받는다.

## 격리 실행기 (선택 사용)

```bash
runner run --task T-12 --stage test --budget 6 --path src/a.py --path tests/a_test.py -- bash tests/a_test.sh
runner status --task T-12
```

- 현재 변경본의 식별자를 계산하고, 기준 커밋의 임시 worktree에 같은 내용을 옮긴 뒤 다시 계산해 같을 때만 실행한다. 실제 작업 디렉터리와 인덱스는 읽기만 한다. 임시 worktree는 끝나면 지운다.
- 출력은 `team-runs/<task>/<단계>-<식별자 앞 12자>-<회차>.log`에 남긴다. 실패할 때만 끝의 최대 64KiB에서 마지막 40줄을 보여 준다.
- 이벤트는 `team-runs/<task>.jsonl`의 `attempt.started`와 `attempt.finished`다. `task`, `revision`, `attempt`, `stage`가 같은 종료 이벤트는 한 번만 반영한다. 명령이 없거나 임시 worktree를 만들지 못해도 시작한 회차를 `failed`나 `held`로 닫는다.
- `--budget`은 작업 전체의 실행 예산이다. 변경본이 바뀌어도 차감하며, 처음 준 값을 `team-runs/<task>.budget`에 저장해 다음 실행에서 더 크게 주어도 늘지 않는다. 예산을 넘으면 실행하지 않고 회차 0의 `held`(`task_budget_exhausted`)로 남겨 실제 회차와 겹치지 않는다. 종료 코드는 0 passed, 1 failed, 3 held다.
- 절대 경로나 트리 밖을 가리키는 심볼릭 링크가 변경본이나 추적 파일에 있으면 실행하지 않고 `held`(`unsafe_symlink <경로>`)로 남긴다.
- `--path`를 주면 그 경로만, 생략하면 추적 파일과 무시되지 않은 새 파일 전체를 고정한다. 전체 고정 실행은 이후 새 파일이 생겨도 `runner status`에서 `현재 변경본과 다름`으로 표시한다.
- tmux 파인, 역할 구성, 모델은 바꾸지 않는다. 독립 리뷰어가 요구 명령을 직접 실행하는 절차도 그대로다. 실행기 결과는 같은 식별자의 참고 증거로만 쓴다.
