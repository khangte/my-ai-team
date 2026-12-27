# 토큰 비용 구조와 절감 장치

- 최초 작성일: 2026-08-20
- 현행 설명 정리일: 2026-12-28

이 문서는 현재 저장소가 구성하는 절감 장치와 확인 위치를 안내한다.
모델과 작업량에 따라 비용이 다르므로 파인 수만으로 비용 배수를 계산하지 않는다.

## 현행 설정과 확인 위치

아래는 로컬 코드, 설정을 대조한 설명이다. 실측이라고 적은 항목 외에는 CLI, 플러그인의 실제 주입량과 비용을 재측정한 결과가 아니다.
프로젝트에 별도 설정이 있으면 저장소 기본값보다 우선한다.

| 항목 | 현재 구성 | 원본 |
| --- | --- | --- |
| 팀, 모델 | 두 파인(`claude`, `codex`)의 모델, effort 지정, 모델 접두사로 공급자 결정 | [team/members.conf](../../team/members.conf) |
| Claude 플러그인 | 플러그인 목록 전체를 프로젝트 local 범위에 설치 | [config.claude.sh](../../team/config.claude.sh) |
| Codex 플러그인 | 플러그인 목록 전체를 격리 `CODEX_HOME`(`.team/codex/.codex-home`)에 설치 | [config.codex.sh](../../team/config.codex.sh) |
| Claude 번들, 컨텍스트 설정 | `CLAUDE_CODE_DISABLE_BUNDLED_SKILLS=1`, `CLAUDE_CODE_DISABLE_1M_CONTEXT=1` 주입 | [setup-team.sh](../../setup-team.sh)의 `start_claude_in_pane` |
| Claude 미사용 도구 제외 | `permissions.deny`로 `Artifact`, `ArtifactComments`, `ArtifactData` 정의를 컨텍스트에서 제외(2026-12-26 `claude -p` 실측: 첫 요청 39.9K에서 30.2K 토큰, 응답 시간은 차이 없음) | [setup-team.sh](../../setup-team.sh)의 `start_claude_in_pane` |
| Claude 미사용 도구 추가 제외 | `permissions.deny`로 `ScheduleWakeup`, `ReportFindings`, `ListAgents` 정의를 제외(2026-12-28 `claude -p` 12쌍 실측: 첫 요청 29.0K에서 25.9K 토큰, 응답 시간은 차이 없음). 파인에서 예약 재개와 `/loop` 자가 조절은 쓸 수 없다 | [setup-team.sh](../../setup-team.sh)의 `start_claude_in_pane` |
| 중복 종료 신호 억제 | 보고 마커가 있으면 Stop의 미보고 신호 생략. 0번 파인(Claude)은 자기 자신에게 종료 신호를 보내지 않음 | `stop_hook_cmd_for_role` |
| 통신, 출력 절약 | `say` 큐, 형식 있는 보고, 동일 구간 반복 열람 제한 | [메시징 가이드](pane-messaging.md), [팀 지침](../../team/prompts/common.md) |

모델과 플러그인 배분은 위 설정 파일을 기준으로 확인한다.
현행 플러그인 설치 방식은 [README](../../README.md#지침과-스킬), 운영은 [README](../../README.md#운영)를 참고한다.

## 참고

- 현행 운영: [README](../../README.md#운영)
- 통신과 보고: [패널 메시징 가이드](pane-messaging.md)
