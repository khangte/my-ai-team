# 기준선 요약

| 항목 | 값 |
| --- | --- |
| 확인 유형 | 실모델 |
| 기준 커밋 | ab15dc9 |
| 세션 | blive |
| 사건 | 유효 598 · 손상 0 · 중복 0 |

## 역할

| 역할 | 공급자 | CLI | 설정 모델 | 관측 모델 | 추론 강도 | 인증 |
| --- | --- | --- | --- | --- | --- | --- |
| lead | claude | 2.1.335 | claude-sonnet-5-5 | claude-sonnet-5-5 | high | oauth_access_token |
| architect | codex | 0.172.0 | gpt-6.2-sol | gpt-6.2-sol | high | chatgpt_access_token |
| backend | claude | 2.1.335 | claude-opus-5-5 | claude-opus-5-5 | medium | oauth_access_token |
| reviewer | codex | 0.172.0 | gpt-6.2-sol | gpt-6.2-sol | medium | chatgpt_access_token |

## 기동

| 구간 | 관측/분모 | 중앙값 | P95 (n) |
| --- | --- | --- | --- |
| 사전 점검 | 9/9 | 1270.1ms | 1340.7ms (n=9) |
| 파인 준비 · lead | 9/9 | 4339.3ms | 4725.1ms (n=9) |
| 파인 준비 · architect | 9/9 | 8747.4ms | 19297.9ms (n=9) |
| 파인 준비 · backend | 9/9 | 4586.1ms | 4722.7ms (n=9) |
| 파인 준비 · reviewer | 9/9 | 8746.4ms | 19298ms (n=9) |
| 첫 훅 · lead | 9/9 | 3233.8ms | 3673.1ms (n=9) |
| 첫 훅 · architect | 6/9 | 11204.2ms | 16167.1ms (n=6) |
| 첫 훅 · backend | 9/9 | 3281.9ms | 3673.1ms (n=9) |
| 첫 훅 · reviewer | 8/9 | 14670ms | 352836ms (n=8) |

## 전달 (요청 37건)

| 지연 | 관측/분모 | 중앙값 | P95 (n) |
| --- | --- | --- | --- |
| 총 전달 | 36/37 | 489.5ms | 48903.3ms (n=36) |
| 유휴 후 전달 | 36/37 | 489.5ms | 2112.2ms (n=36) |
| 수신 턴 | 36/37 | 9997.7ms | 102534.1ms (n=36) |

| 상태 | 건수 |
| --- | --- |
| 수신 | 36 |
| 오배달 | 0 |
| 중복 | 0 |
| 유실 확인 | 0 |
| 미확인 | 1 |
| 시도 실패 · input_stuck | 0 |
| 시도 실패 · send_error | 0 |
| 전달 실패 · immediate | 0 |
| 전달 실패 · retries_exhausted | 0 |
| 수동 복구 | 0 |
| 기동 실패 | 0 |

## 턴

| 공급자 | 시작 | 종료 연결 | 중단 | 미연결 |
| --- | --- | --- | --- | --- |
| claude | 51 | 51 | 0 | 0 |
| codex | 25 | 25 | 0 | 0 |

## 작업 (시작 9건)

| 유형 · 준비 | 관측/분모 | 중앙값 | P95 (n) |
| --- | --- | --- | --- |
| design_review · cold | 1/1 | 166741.9ms | 166741.9ms (n=1) |
| design_review · warm | 2/2 | 134275.2ms | 136779.6ms (n=2) |
| read_only · cold | 1/1 | 31476ms | 31476ms (n=1) |
| read_only · warm | 2/2 | 31448.1ms | 31450.8ms (n=2) |
| small_change · cold | 1/1 | 126480.4ms | 126480.4ms (n=1) |
| small_change · warm | 2/2 | 1502655.5ms | 1503169.8ms (n=2) |

| 작업 | 유형 | 준비 | 결과 | 소요 | 메시지 | 수신 | 전달 대기 | claude 입력/출력 | codex 입력/출력 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 9d8bbedc | small_change | cold | approval_unverified | 126480.4ms | 5 | 5 | 76323.8ms | 미확인 | 270546/1654 |
| 6ad56891 | small_change | warm | timed_out | 1503169.8ms | 3 | 3 | 1689.4ms | 미확인 | 95760/549 |
| 12f007ee | small_change | warm | timed_out | 1502141.3ms | 3 | 2 | 1020.2ms | 미확인 | - |
| 2b77f0d6 | read_only | cold | collected | 31476ms | 3 | 3 | 1865.5ms | 미확인 | - |
| 69d3b30a | read_only | warm | collected | 31445.4ms | 3 | 3 | 1275ms | 미확인 | - |
| 610e5bcd | read_only | warm | collected | 31450.8ms | 3 | 3 | 1236.6ms | 미확인 | - |
| 4269d84b | design_review | cold | approval_unverified | 166741.9ms | 6 | 6 | 100592.8ms | 미확인 | 513673/4219 |
| 2e93d768 | design_review | warm | approval_unverified | 136779.6ms | 5 | 5 | 37158.3ms | 미확인 | 433319/4311 |
| 8ffe9af9 | design_review | warm | approval_unverified | 131770.7ms | 6 | 6 | 41435.4ms | 미확인 | 429919/3473 |

## 사용량

공급자별 입력·캐시 의미가 달라 공급자 간 합산하지 않는다. 미확인은 0이 아니다.

| 공급자 | 범위 | 단위 | 입력 | 캐시 읽기 | 캐시 쓰기 | 출력 |
| --- | --- | --- | --- | --- | --- | --- |
| codex | attempt | 시도 99 | 2097013 | 1906816 | 0 | 15250 |

| 공급자 | 사용량 연결 턴 |
| --- | --- |
| claude | 0/51 |
| codex | 25/25 |
