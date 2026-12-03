# 혼합 팀 기준선 측정 — 격리 실행과 결과 인계

- 최초 작성일: 2026-12-03

Claude/Codex 혼합 팀의 기동·전달·턴·사용량 기준선을 수집하는 방법을 설명한다.
관련 코드는 [lib/team-baseline.py](../../lib/team-baseline.py), [setup-team.sh](../../setup-team.sh), [bin/say](../../bin/say)이다.
기록에는 허용된 메타데이터만 남긴다. 프롬프트, 메시지, 툴 입출력, 답변, 오류 원문, 화면 덤프는 기록하지 않는다.

## 구성

| 구성 | 역할 |
| --- | --- |
| `TEAM_BASELINE_DIR` | 계측을 켜는 유일한 스위치. 비어 있으면 기존 동작과 같다. |
| `RUN_DIR/run.json` | 실행 명세(소유자 전용). `kind`(synthetic/live), `revision`, `project`, `tmux_socket`, `session_name`, `roles[{role, provider, cli_version, model, effort, auth_mode}]` |
| `RUN_DIR/events.jsonl` | 사건 기록(0600). 한 줄이 사건 하나다. |
| `team-baseline.py record` | 실험자가 남기는 사건. 예: `task_started`, `task_finished`, `manual_recovery` |
| `team-baseline.py hook` | 생성된 훅이 호출한다. 공급자 훅을 같은 사건 형태로 투영한다. |
| `team-baseline.py verify` | `setup-team.sh`가 기동 전에 격리 조건을 확인할 때 쓴다. |
| `team-baseline.py summarize` | 요약을 Markdown으로 stdout에 낸다. 입력이 같으면 출력도 같다. |

`RUN_DIR`은 현재 사용자 소유이고 권한이 0700이어야 한다. 조건이 맞지 않으면 기록을 거부한다.

### 훅 투영

| 공급자 훅 | 사건 | 비고 |
| --- | --- | --- |
| SessionStart | `hook_seen` | 관측 모델은 공급자가 줄 때만 기록한다. |
| UserPromptSubmit | `turn_started` | 프롬프트가 `[baseline:<message_id>:<task_id>]`로 시작할 때만 두 ID를 읽는다. |
| Stop | `turn_stopped` | |
| StopFailure (Claude) | `turn_interrupted` | API 오류로 끝난 턴이다. Claude는 사용자 중단 시 훅을 내지 않는다. |
| Interrupt (Codex) | `turn_interrupted` | 사용자 중단 |
| PostModelRequest (Codex) | `usage` (`attempt`) | `input_tokens`, `cached_input_tokens`→`cache_read_tokens`, `cache_write_input_tokens`→`cache_write_tokens`, `output_tokens`. 실패·취소 시도도 분모에 넣는다. |

계측 실행에서는 원문을 남기는 `log-hook` 연결을 빼고 기록기로 바꾼다. busy, report, drain 훅은 그대로 둔다.
Codex 0.172.0 실페이로드의 키 구조는 아래 [Codex 훅 실페이로드](#codex-훅-실페이로드-01720-키-구조만-기록)에 정리했다.

## 격리 조건

`setup-team.sh`는 `TEAM_BASELINE_DIR`이 있으면 기동 전에 아래 조건을 모두 확인하고, 하나라도 어기면 종료한다.

- 프로젝트 경로와 tmux 소켓이 명세와 같고 `RUN_DIR` 아래에 있다. 운영 서버의 `$TMUX`를 물려받은 경우도 여기서 거부한다.
- 세션 이름이 명세와 같고, 같은 이름의 세션이 아직 없다.
- busy, report, queue 상태 디렉터리가 `RUN_DIR` 아래에 있다. 상대 경로는 확인 전에 절대 경로로 바꾼다. 파인은 다른 cwd에서 돌기 때문이다.
- 공급자 홈(`HOME`, `CODEX_HOME` 또는 `HOME/.codex`, `CLAUDE_CONFIG_DIR` 또는 `HOME/.claude`)이 `RUN_DIR` 아래에 있다. 상속된 오버라이드가 원래 인증으로 연결되는 것을 막는다.
- 같은 `RUN_DIR`의 기동은 `RUN_DIR/setup.lock`으로 직렬화한다. 잠금은 파인 기동이 끝나면 풀린다. 실험 모드에서는 세션을 종료하지 않으며, 사전 점검 중에 세션이 생겨도 종료하지 않고 거부한다.
- 역할과 공급자 구성이 명세와 같다.
- Codex 역할의 `.codex/hooks.json`에 사용자 파일이 남아 있으면 기동하지 않는다. 그 훅이 원문을 남기는지 보장할 수 없기 때문이다.

운영 팀에는 `./bin/team status`와 tmux 메타데이터 조회만 쓴다. 재기동, 메시지 주입, 훅이나 역할 홈 갱신은 하지 않는다.

## 실모델 전 사전 검증

### 2026-12-03 결과: Codex 미통과 → lead 조건부 승인 후 실측

환경은 WSL2이고, Claude Code 2.1.335와 Codex 0.172.0을 썼다. 사전 검증은 다음과 같이 격리했다.

- `HOME`(=Codex `CODEX_HOME` 상위), tmux 소켓, 프로젝트를 모두 `mktemp -d` 아래 0700 디렉터리에 두었다.
- 사용자 수준 `~/.claude` 설정과 훅, 운영 `~/.codex`는 읽히지 않는다.
- 인증은 갱신 토큰 없이 접근 토큰만 넘겼다. 격리 사본이 토큰을 회전시켜 운영 세션의 로그인을 끊지 않게 하려는 조치다.
  - Claude: `CLAUDE_CODE_OAUTH_TOKEN` 환경변수. `/status`에서 `Auth token: CLAUDE_CODE_OAUTH_TOKEN`으로 확인했다.
  - Codex: `auth.json` 사본에서 `refresh_token`을 비우고 `last_refresh`를 현재 시각으로 바꿨다.
- 대화형 TUI(팀과 같은 방식)에 합성 표식 한 줄을 보내 응답을 받고 종료했다. 그 뒤 격리 홈 전체와 운영 `~/.claude`, `~/.claude.json`, `~/.codex`에서 표식을 `grep -rl`로 찾았다.

| 공급자 | 설정 | 표식 검출 위치 | 판정 |
| --- | --- | --- | --- |
| Claude | `CLAUDE_CODE_SKIP_PROMPT_HISTORY=1` | 없음. 시작 화면에 "Transcript saving is off"가 표시됐다. | 통과 |
| Codex | `[history] persistence = "none"` | `sessions/…/rollout-*.jsonl`, `thread_history_1.sqlite`, `state_5.sqlite-wal` | **미통과** |

- `history.persistence = "none"`은 `history.jsonl`만 막는다. 대화형 TUI의 롤아웃과 상태 DB에는 본문이 남는다.
- `--ephemeral`은 `codex exec`에만 있다. Claude의 `--no-session-persistence`는 `--print`에서만 동작한다.
- 운영 홈의 표식 검출은 이 검증을 수행한 backend 세션 자신의 트랜스크립트(명령 인자) 1건뿐이었다. 운영 `~/.codex`에서는 검출되지 않았다.
- 격리 디렉터리(인증 사본, Codex 본문 포함)는 검증 직후 삭제했다. 운영 세션·파인 ID와 `team/members.conf` 체크섬은 변하지 않았다.

#### Codex 훅 실페이로드 (0.172.0, 키 구조만 기록)

격리 Codex에 키 경로와 값 타입만 남기는 훅을 붙였다. 짧은 턴 1회를 끝까지 실행하고, 다른 턴 1회는 Esc로 중단했다. 값은 기록하지 않았다(`status` 열거값만 예외).

| 훅 | 관측 키 |
| --- | --- |
| `PostModelRequest` (완료) | `attempt_number`, `cwd`, `error`(null), `hook_event_name`, `kind`, `model`, `request_id`, `response_id`, `session_id`, `status=completed`, `thread_id`, `token_usage.{input_tokens, cached_input_tokens, cache_write_input_tokens, output_tokens, reasoning_output_tokens, total_tokens}`(모두 int), `transcript_path`, `turn_id` |
| `PostModelRequest` (중단) | 위와 같음. 다만 `status=cancelled`, `response_id`·`token_usage`는 null이다. |
| `Interrupt` | `cwd`, `hook_event_name`, `model`, `permission_mode`, `session_id`, `transcript_path`, `turn_id` |
| `UserPromptSubmit` | `cwd`, `hook_event_name`, `model`, `permission_mode`, `prompt`, `session_id`, `transcript_path`, `turn_id` |
| `Stop` | `cwd`, `hook_event_name`, `last_assistant_message`, `model`, `permission_mode`, `session_id`, `stop_hook_active`, `transcript_path`, `turn_id` |

- 이 결과에 맞춰 `cache_write_input_tokens`를 `cache_write_tokens`에 매핑했다.
- 중단된 시도는 토큰이 null이므로 사용량 미확인 시도로 분모에 들어간다.
- `prompt`, `last_assistant_message`, `transcript_path`는 기록기가 읽지 않는다.

#### lead 결정 (2026-12-03, 선택지 a)

Codex 자체 저장은 격리된 임시 `CODEX_HOME` 안에서만 허용한다. 조건은 다음과 같다.

- 작업은 합성 임시 프로젝트만 쓴다. 실제 저장소 내용과 비밀값은 넣지 않는다.
- `CODEX_HOME`은 0700 임시 디렉터리다. 표본마다 새로 만들고, 표본이 끝나면 Codex 프로세스를 멈춘 뒤 지우고 삭제를 확인한다.
- 측정 기록과 보고서는 메타데이터만 담는다. Claude는 계속 본문을 저장하지 않는다.
- 격리나 정리가 실패하면 중단하고 lead에 보고한다.

### 재현 절차

1. `pf=$(mktemp -d)`, `chmod 700 "$pf"`. 아래 경로를 모두 `$pf` 아래에 둔다: `HOME`, `CODEX_HOME=$HOME/.codex`, `TMUX_TMPDIR`, 프로젝트(`git init`). `TMUX`와 `TMUX_PANE`은 해제한다.
2. 인증은 접근 토큰만 넘긴다. 위 방식대로 한다.
3. 설정 파일을 만든다.
   - Codex `config.toml`: `[history] persistence = "none"`, 프로젝트 `trust_level = "trusted"`
   - Claude `.claude.json`: 온보딩과 신뢰 대화상자 완료 표시
4. tmux 세션 환경에 `CLAUDE_CODE_SKIP_PROMPT_HISTORY=1`을 넣고, 양쪽 TUI에 합성 표식(`ZZPF<16진수>`)이 든 짧은 지시를 보낸다.
5. CLI를 종료한 뒤 `grep -rlaF "$marker" "$pf" ~/.claude ~/.claude.json ~/.codex`로 파일 이름만 확인한다. 그다음 tmux 서버를 종료하고 `$pf`를 삭제한다.

## 표본 배정

- 동일 커밋, 동일 작업 입력으로 `small_change`, `read_only`, `design_review`를 lead가 승인한 수만큼 수집한다(2026-12-03 승인: 유형별 3건, 총 9건).
- `task_started`의 `warmth`로 첫 기동(`cold`)과 이미 준비된 실행(`warm`)을 나눈다.
- UI 변경 표본에는 UI/UX 검수를, 코드 표본에는 독립 코드 리뷰를 포함한다. 턴 종료만으로 승인을 추론하지 않는다. 승인 여부는 `task_finished outcome=approved|approval_unverified|collected|failed|timed_out`으로 실험자가 남긴다. reviewer의 명시적 승인을 확인하지 못했으면 `approval_unverified`다.
- 표본이 모자라면 유형별 실제 건수, 남은 수와 이유를 보고서에 적는다.

```bash
python3 lib/team-baseline.py record "$RUN" task_started task_id="$TID" case_type=small_change warmth=cold
say lead "[baseline:$MID:$TID] <작업 지시>"        # 접두사의 두 ID만 기록된다
python3 lib/team-baseline.py record "$RUN" task_finished task_id="$TID" outcome=approved
python3 lib/team-baseline.py summarize "$RUN" > "$RUN/summary.md"
```

`MID`와 `TID`는 32자리 소문자 16진수 합성 값이다(`od -An -tx1 -N16 /dev/urandom | tr -d ' \n'`).

## 요약 해석

- **수신 연결** ([판정 10](../architect-review/10_delivery-accounting.md)): 분모는 `send_requested` 한 건씩이다. 같은 ID의 수동 재제출도 새 요청 한 건이다.
  - 요청 키는 `task_id`·`message_id`·예상 수신 역할이고, 구간은 그 요청부터 같은 키의 다음 요청까지다.
  - 수신 턴과 `delivery_failed`는 구간에 든 요청 하나에만 붙인다. 후보가 둘 이상이거나 구간 경계와 같은 시각이면 붙이지 않는다. 최종 결과(수신·다른 역할 수신·최종 실패)는 시각 순으로 귀속하며, 같은 키의 앞선 요청이 아직 미해결이면 뒤 구간의 결과도 어느 요청 것인지 모호하므로 붙이지 않는다(둘 다 미확인). 요청보다 앞선 사건은 잇지 않는다.
  - 예전 기록처럼 실패에 작업 ID·수신 역할이 빠졌으면, 남은 필드로 요청 하나가 정해질 때만 붙인다.
  - 판정: 다른 역할 턴이 붙으면 오배달, 예상 역할 턴이 둘 이상이면 중복, 하나면 수신이다. 수신 없이 최종 실패만 붙으면 유실 확인, 그 밖은 미확인이다. 앞선 실패는 뒤의 재제출 결과에 영향을 주지 않는다.
  - 큐 내부 재시도(`attempt_*`)는 요청을 늘리지 않고 시도 건수로만 센다. 지연은 귀속된 요청의 발신부터 첫 수신까지다.
- **작업 사건**: `task_started`·`task_finished`는 `task_id`가 필수다. 없는 줄은 기록이 거부되고, 이미 있으면 손상으로 센다.
- **턴 연결**: 턴 ID가 있으면(Codex) 같은 세션·턴 ID로만 연결한다.
  - 턴 ID가 없으면(Claude) 같은 파인·세션에서 열린 턴이 하나일 때만 연결한다.
  - 새 시작 전에 열려 있던 턴은 종료 누락으로 본다.
  - 세션이 바뀌면 열린 턴을 미연결로 남긴다.
- **지연**:
  - 총 전달 = 수신 − 발신이다.
  - 유휴 후 전달 = 수신 − 유휴 시작이다. 유휴 시작은 발신 때 유휴였으면 발신 시각이고, 작업 중이었으면 발신과 수신 사이 같은 파인의 마지막 종료 시각이다.
  - 수신 상태를 모르거나, 파인이 바뀌었거나, 그 사이 다른 턴이 있으면 미확인이다.
  - 수신 턴 = 종료 − 시작이다.
- **업무 시간**: `task_finished − task_started`다. 작업별 전달 대기는 구간의 합집합으로 계산해 병렬 대기를 두 번 세지 않는다.
- **통계**: 관측/분모, 중앙값, 최근접 순위 P95와 표본 수를 낸다. 미확인도 분모에 넣는다.
- **사용량**:
  - 같은 `usage_id`는 한 번만 센다.
  - `session_cumulative`는 같은 세션 안에서 마지막 값 − 첫 값으로 계산한다. 예: 100 → 140 → 140 → 165이면 65다.
  - 기준값이 없는 새 세션과 감소한 누적값은 미확인이다.
  - 미확인은 0으로 바꾸지 않는다.
  - Codex `input_tokens`는 캐시 입력을 포함하고 Claude 정의와 다르므로 공급자끼리 합산하지 않는다.
  - Claude는 훅으로 토큰을 주지 않는다. 확인 가능한 공급자 숫자를 따로 얻은 경우에만 `record usage usage_scope=session_cumulative ...`로 넣는다. 그 밖은 미확인으로 남긴다.
- **확인 유형**: `run.json`의 `kind`에 따라 `합성` 또는 `실모델`로 표시한다. 운영 팀 관측은 `운영 스냅샷`으로 따로 적는다.

## 격리 합성 실험

[tests/team_baseline_synthetic.sh](../../tests/team_baseline_synthetic.sh)는 실행 디렉터리 아래 비공개 tmux 서버에 가짜 에이전트 4개를 띄우고 `bin/say`로 유휴 전송을 보낸다. 에이전트는 Claude 역할 2개와 Codex 역할 2개다. 실모델과 운영 서버는 쓰지 않는다. CI에서는 돌지 않는다.

```bash
tests/team_baseline_synthetic.sh 25   # 역할당 25건, 총 100건. 요약 경로를 출력한다
```

### 2026-12-03 결과 (합성, WSL2)

환경은 WSL2(Linux 6.18), tmux, `bin/say`, 가짜 에이전트다. 실행 디렉터리는 `/tmp/tmp.1obSAAcmWk`이다.

| 지표 | 관측/분모 | 중앙값 | P95 (n) |
| --- | --- | --- | --- |
| 총 전달 | 100/100 | 390.5ms | 403.3ms (n=100) |
| 유휴 후 전달 | 100/100 | 390.5ms | 403.3ms (n=100) |
| 수신 턴(가짜 에이전트) | 100/100 | 233.9ms | 364.2ms (n=100) |

- 수신 100건이다. 오배달, 중복, 유실, 미확인, 시도 실패는 모두 0건이다.
- 사용량 연결 턴은 codex 50/50, claude 0/50이다. Claude는 훅 토큰 소스가 없어 미확인이다.
- 유휴 전송 지연 약 390ms 가운데 약 300ms는 `submit_message`가 첫 Enter 전에 두는 고정 대기 0.3초다. 나머지는 `say`의 자체 처리와 사건 기록 시간이다. 잔류 검사 전 0.2초 대기는 수신 이후라서 이 지연에 들어가지 않는다.
- 새 파일에서 본문 문자열은 검출되지 않았다. `events.jsonl`과 `summary.md`는 0600이다.

### 운영 스냅샷 (2026-12-03, `team status` 1회)

| 역할 | 준비 | 대기 | 시작 훅 |
| --- | --- | --- | --- |
| lead | 준비 완료 | 0 | 관측됨 |
| architect | 준비 완료 | 0 | 관측됨 |
| backend | 작업 표시 있음 | 0 | 관측됨 |
| reviewer | 준비 완료 | 0 | 미확인 |

착수 전과 완료 시점에 `team/members.conf` 체크섬과 운영 세션·파인 ID(team1 %2–%5, prep %0–%1)를 대조했고 모두 일치했다.

## 격리 실모델 실험

[tests/team_baseline_live.sh](../../tests/team_baseline_live.sh)가 표본 하나마다 다음을 수행한다. 실모델 비용이 들기 때문에 CI에서는 돌지 않는다.

1. 새 0700 `HOME`·합성 프로젝트·tmux 소켓을 만든다. 갱신 토큰을 뺀 접근 토큰만 넘긴다.
2. 실제 `setup-team.sh`로 혼합 팀(lead·backend Claude, architect·reviewer Codex)을 띄운다.
3. 작업 하나를 측정한다.
4. 실험 tmux와 프로세스를 멈추고 표본 디렉터리를 지운 뒤 삭제와 격리를 확인한다.

```bash
RUN=$(tests/team_baseline_live.sh init)
tests/team_baseline_live.sh sample "$RUN" small_change cold    # 유형 · cold|warm
tests/team_baseline_live.sh summarize "$RUN"                   # RUN/summary.md
```

- **합성 프로젝트**: `calc.py`(add/sub/mul/div)와 `test_calc.py`(add/sub 테스트)다. 작성자와 시각을 고정해 표본마다 같은 커밋 해시가 된다.
- **팀 구성**: 운영과 같은 역할·모델·추론 강도를 쓴다. 프로젝트 `team/config.*.sh`로 플러그인과 스킬 설치는 끈다. 역할 지침은 저장소 `team/*.md`를 그대로 쓴다.
- **작업 지시**: 유형별로 고정 문구 하나를 쓴다. 지시 안에서 lead와 팀원에게 `say` 메시지 앞에 `[baseline:<새 ID>:<작업 ID>]`를 붙이도록 요청한다. reviewer는 승인할 때 자기 출력에 `REVIEW-VERDICT: APPROVED` 줄을 단독으로 출력한다. 완료되면 lead가 `BASELINE-COMPLETE`를 출력하게 한다. (판정 줄 요청은 아래 9건 실측 뒤에 추가했다.)
- **cold/warm**: `cold`는 기동 직후 첫 작업이다. `warm`은 모든 파인에 접두사 없는 준비 턴을 한 번 보낸 뒤의 작업이다.
- **종료 판정**: 실행 스크립트가 화면을 파일에 쓰지 않고 메모리에서만 확인한다.
  - 정상 종료: 모든 역할의 마지막 턴이 종료되고 큐가 비었으며, lead 완료 신호가 20초 이어진 경우
  - 완료 신호 없는 종료: 모든 역할이 180초 유휴인 경우. 이때는 `approved`로 기록하지 않는다.
  - 시간 초과: 25분
- **결과 판정**: 파일 상태, 메타데이터, reviewer 파인의 판정 줄(메모리에서만 확인)을 본다. `judge_outcome`이 결정한다.
  - 작업물 조건: `small_change`는 `clamp` 존재와 테스트 통과, `read_only`는 원본 파일 불변과 lead 응답의 `mul`·`div`, `design_review`는 설계 노트 존재와 `calc.py` 불변이다. 못 채우면 `failed`다.
  - `read_only`나 reviewer 턴 종료가 없는 경우는 `collected`다.
  - reviewer 턴 종료, reviewer 판정 줄, lead 완료 신호가 모두 있어야 `approved`다. 판정 줄이나 완료 신호가 없으면 `approval_unverified`다.
- **격리 확인**: 표본 태그가 허용 위치 밖에서 하나라도 검출되거나, 검사 중 읽기 오류·시간 초과가 나면 종료 코드 2로 멈춘다.
  - 허용 위치: 실제 Codex 역할 홈(`project/.team/<architect|reviewer>/.codex-home/`), `say` 임시 상태(`queue/`·`say/`). 합성 프로젝트 작업물·격리 `HOME/.codex`·공용 Codex 자산 홈은 허용하지 않는다.
  - 성공하면 `confinement ok (codex_home=N transient=M), wiped`처럼 위치 분류별 건수만 출력한다.
  - 검사 대상: 실행 디렉터리 전체, `/tmp/claude-$UID`, 운영 `~/.claude`·`~/.claude.json`·`~/.codex`
  - 정리 직후에 한 번 더 검사한다.
  - 실행 스크립트는 상속된 `CODEX_HOME`을 표본 홈으로 고정하고 `CLAUDE_CONFIG_DIR`은 지운다. 토큰 원본과 운영 홈 검사 대상은 실행 시점의 오버라이드(없으면 `~/.codex`·`~/.claude`)를 따른다.
  - 판정·격리 함수는 [tests/team_baseline_live_test.sh](../../tests/team_baseline_live_test.sh)가 고정 입력으로 검증한다(CI 포함).

### 2026-12-03 결과 (실모델, WSL2)

환경은 WSL2(Linux 6.18), Claude Code 2.1.335, Codex 0.172.0이다. 기준 커밋은 `ab15dc9`(작업 트리 변경 포함)이다. 실행 디렉터리는 `/tmp/blive.EKvzXi`이고, 그 안의 `summary.md`는 같은 입력으로 다시 만들면 내용이 같다.

| 유형 | 실행 | 결과 | 작업 시간 (cold / warm) |
| --- | --- | --- | --- |
| small_change | 3 | approval_unverified 1, timed_out 2 | 126.5s / 1502.7s(시간 초과) |
| read_only | 3 | collected 3 | 31.5s / 31.4s |
| design_review | 3 | approval_unverified 3 | 166.7s / 134.3s |

| 지표 | 관측/분모 | 중앙값 | P95 (n) |
| --- | --- | --- | --- |
| 총 전달(표식 메시지) | 36/37 | 489.5ms | 48903.3ms (n=36) |
| 유휴 후 전달 | 36/37 | 489.5ms | 2112.2ms (n=36) |
| 수신 턴 | 36/37 | 9997.7ms | 102534.1ms (n=36) |
| 파인 준비 Claude (lead/backend) | 9/9 · 9/9 | 4339.3 / 4586.1ms | 4725.1 / 4722.7ms (n=9) |
| 파인 준비 Codex (architect/reviewer) | 9/9 · 9/9 | 8747.4 / 8746.4ms | 19297.9 / 19298ms (n=9) |

- 유형별 3건이라 P95는 탐색값이다. 표에서 cold는 1건, warm은 2건의 중앙값이다.
- **전달**: 수신 36, 미확인 1이다. 오배달, 중복, 유실 확인, 시도 실패, 수동 복구는 모두 0이다. 총 전달 P95가 큰 것은 바쁜 수신자의 큐 대기 때문이다. 유휴 후 전달 P95는 2.1초다.
- **턴**: Claude 51/51, Codex 25/25가 종료와 연결됐다. 중단과 미연결은 0이다.
- **사용량**:
  - Codex는 시도 범위 99건으로 입력 2,097,013, 캐시 읽기 1,906,816, 캐시 쓰기 0, 출력 15,250이다. 턴 연결은 25/25다.
  - Claude는 0/51 미확인이다. 훅에 토큰 정보가 없고 본문 비저장 설정이라 로컬 트랜스크립트도 없다. 따라서 작업별 Claude 사용량은 모두 미확인이며 비용 0이 아니다.
  - Codex를 쓰지 않은 작업(read_only 3건, 3번째 small_change)의 Codex 칸은 `-`다.
- **첫 훅**: Codex의 첫 훅(`SessionStart`)은 첫 입력 때 발생한다. 그래서 Codex의 "첫 훅" 값은 준비 시간이 아니라 첫 메시지까지의 시간이다. 표본에 따라 architect·reviewer 관측이 없다(architect 6/9, reviewer 8/9).
- **격리**: 9건 모두 당시 기준의 격리 확인과 삭제 확인을 통과했다(아래 증거 대조의 한계 참고). `events.jsonl`, `run.json`, `summary.md`는 0600이다. 표본 태그와 작업 문구는 검출되지 않았고, 기록 키는 허용 스키마뿐이다. 실험 프로세스, `/tmp/blpf.*`, `/tmp/claude-$UID`의 실험 디렉터리도 남지 않았다.

#### 증거 대조 (architect 재검토, 2026-12-03)

- **승인**: 9건 실행 당시 스크립트는 reviewer 턴 종료와 lead 완료 신호만으로 `approved`를 기록했다. 명시적 승인은 기록하지 않았다.
  - 남은 증거는 메타데이터뿐이다(reviewer→lead 메시지 존재, 턴 종료). 본문을 남기지 않았고 표본 디렉터리는 지워져 승인 내용을 확인할 수 없다.
  - 그래서 4건(small_change cold 1, design_review 3)의 `task_finished`를 `approval_unverified`로 바꿨다. `events.jsonl`에서 이 결과값만 원자적으로 고쳤고 다른 사건은 그대로다. `summary.md`를 다시 만들었다.
- **격리**: 당시 검사는 합성 프로젝트 전체와 격리 `HOME/.codex`를 허용했고, `grep` 읽기 오류를 무시했다. 허용 위치에서 검출된 경로도 남기지 않았다.
  - 따라서 9건에서 표본 태그가 실제 Codex 역할 홈에만 있었는지는 확인할 수 없다. 표본 디렉터리는 지워져 다시 검사할 수 없다.
  - 확인된 것: 실행 디렉터리의 기록 파일(`events.jsonl`, `run.json`, `summary.md`), `/tmp/claude-$UID`, 운영 `~/.claude`·`~/.claude.json`·`~/.codex`에는 태그가 없었다(표본마다, 정리 후 재검사 포함). 표본 디렉터리 삭제도 확인됐다.
  - 확인 못 한 것: 합성 프로젝트 작업물(Codex 홈 밖)에 태그가 있었는지, 검사 중 읽기 오류가 있었는지.
- 9건 상한을 지키려고 다시 측정하지 않았다. 강화한 판정과 격리 검사는 다음 실측부터 적용된다.

#### small_change warm 2건 시간 초과의 원인

두 건 모두 팀 작업은 약 1분 안에 멈췄다. 처음 실행 스크립트의 유휴 판정이 busy 표시에 의존했기 때문에 끝을 알아채지 못했다.

- **2번째 표본**: lead → backend → reviewer → lead 순서로 진행됐고 +39초 이후 모든 파인이 유휴였다. 그러나 busy 표시가 남아 유휴로 판정되지 않았다.
- **3번째 표본**: 준비 턴에서 architect(Codex)에 보낸 메시지가 `submit_ok`를 받았지만 `turn_started`가 없었다. 제출 추정이 맞지 않은 사례다.
  - `say`가 제출할 때 붙인 임시 busy 표시는 다음 `is_busy` 확인 때만 회수된다. 그래서 표시가 남았다.
  - 운영에서도 같은 상황이면 다음 발신이 큐로 가고 회수될 때까지 지연된다. 후속 확인이 필요하다.
- **판정 변경과 측정**: 4번째 표본부터는 기록된 턴 사건과 큐로 유휴를 판정한다. 9건 표본 수를 지키려고 다시 측정하지 않았다. 두 건의 작업 시간은 실제 작업 시간이 아니라 판정 지연이다.

## 결과 인계

1. `bash tests/team_baseline_test.sh`와 `for t in tests/*_test.sh; do bash "$t" || exit; done`을 통과시킨다.
2. 실행 디렉터리의 `summary.md`와 이 문서의 결과 절을 갱신한다. 원문은 붙이지 않는다.
3. 실행 환경(macOS, WSL, Docker 중 실제 쓴 것), 사전 검증 통과 여부, 재현 명령과 요약 경로를 reviewer에 보내 독립 검증을 요청한다.
4. 실모델 표본이 막혔으면 막힌 이유(사전 검증, 표본 수 승인 등)와 확보한 지표를 lead에 보고한다.
