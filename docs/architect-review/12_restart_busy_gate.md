# 12. 역할 재기동과 활성 턴의 busy 상태 분리

**상태 `deferred`** — 이번 수정 범위는 재기동 마커를 `start`로 바꿔 기존 유예 시간이 적용되도록 하는 데 한정하며, 기동 게이트와 파인 잠금은 후속 과제로 이연한다.

`restart-busy-fix`의 차단 지적 1건을 수용한다. `@team_start_state`를 `say`의 기동 게이트로 사용하고, 기존 busy 파일은 제출 중이거나 진행 중인 턴을 추적하는 데 사용한다.

## 판정 근거

`setup-team.sh:886`의 재기동 경로와 `UserPromptSubmit` 훅은 같은 파인 키의 busy 파일에 `hook`을 쓴다. code-reviewer는 격리 tmux에서 실제 `say`와 생성된 Claude 훅으로 충돌을 재현했다. Claude `SessionStart`가 파일을 지운 뒤 `say`가 프롬프트를 제출하면 `UserPromptSubmit`이 같은 경로에 새 마커를 만든다. 현재 패치의 기동 완료 처리(`setup-team.sh:1453`)는 이 새 마커를 지운다. 파일의 `hook` 값으로는 어느 쪽에서 썼는지 구분할 수 없다.

별도 tmux 소켓에서 `respawn-pane -k` 전후를 확인했다. `pane_pid`가 바뀌어도 파인 키와 `@team_start_state=starting`은 유지된다. Codex가 첫 프롬프트를 받기 전에 `SessionStart`를 실행하지 않는 경우에도 기동 스크립트가 이 옵션으로 전송을 열 수 있다.

## 수정 지시

1. `setup-team.sh`에서 사전 점검이 끝나면 대상 파인을 교체하기 전에 `starting`을 설정한다. 이전 파인 교체가 성공한 뒤 새 에이전트를 실행하기 전에 이전 턴의 busy 파일을 한 번 정리한다. 기동용 `hook` 파일 생성과 준비 완료 분기의 busy 파일 삭제를 제거한다. 교체·기동 실패는 전송이 차단되는 상태로 처리한다.
2. `bin/say`의 직접 제출과 큐 watcher 및 `--drain-one`이 같은 기동 상태 판정을 사용한다. `starting`과 `failed`에서는 큐를 보존하고, 제출 직전 기동 상태가 바뀌었으면 보내거나 전달 실패 횟수를 소모하지 않고 대기한다. `SAY_NOWAIT`는 준비된 파인에서 기존과 같이 동작한다. 기동 옵션이 없는 기존 파인은 기존 busy 판정으로 전달한다.
3. 기동 성공 분기에서 파인 설정을 마치고 `ready`를 게시한 뒤 `say --drain`을 호출한다. 기동 전에 적재된 FIFO 큐가 다시 흐르고, 첫 제출과 이후 턴은 기존 `say` 선점과 lifecycle 훅이 관리한다. `SessionStart`의 세션 정리와 Stop 계열 훅의 턴 정리도 이 파일의 수명 주기에 속한다.

## 재리뷰 완료조건

- 격리 tmux에서 Claude `SessionStart` 이후의 직접 전송과 기존 큐 전송을 각각 검증한다. `starting` 동안 입력과 큐 소비가 없어야 한다. `ready` 뒤 생성된 `hook` 마커는 기동 종료 뒤에도 남아야 하고, 다음 큐 항목은 Stop 이후 순서대로 제출되어야 한다.
- 첫 프롬프트 전에 `SessionStart`를 실행하지 않는 Codex 대역에서, 기동 중 적재한 메시지가 `ready` 뒤 첫 프롬프트로 제출되는지 확인한다. 재기동 실패 시에는 대기 항목을 보존하고 다음 성공 시에 전달한다.
- `tests/team_restart_role_test.sh`와 `tests/say_test.sh`로 기존 파인과 전송 경로를 확인한다. 이 판정에서는 구현 전 상태 전이만 확인했다.
