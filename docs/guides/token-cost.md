# 토큰 비용 구조와 절감 장치

- 최초 작성일: 2026-08-20
- 현행 설명 정리일: 2026-11-10

이 문서는 현재 저장소가 구성하는 절감 장치와 과거 실측을 구분한다.
역할 수·모델·작업량이 다르므로 파인 수만으로 비용 배수를 계산하지 않는다.

## 현행 설정과 확인 위치

아래는 로컬 코드·설정을 대조한 설명이다. CLI·플러그인의 실제 주입량과 비용을 재측정한 결과는 아니다.
프로젝트에 별도 설정이 있으면 저장소 기본값보다 우선한다.

| 항목 | 현재 구성 | 원본 |
| --- | --- | --- |
| 팀·모델 | `MEMBERS`에서 역할·모델·effort 지정, 모델 접두사로 공급자 결정 | [team/config.sh](../../team/config.sh) |
| Claude 스킬·플러그인 | 역할별 스킬 링크와 `--settings` 활성화 설정 구성 | [config.claude.sh](../../team/config.claude.sh) |
| Codex 스킬·플러그인 | 역할별 `CODEX_HOME`과 스킬 링크로 구성 | [config.codex.sh](../../team/config.codex.sh) |
| Claude 번들·컨텍스트 설정 | `CLAUDE_CODE_DISABLE_BUNDLED_SKILLS=1`, `CLAUDE_CODE_DISABLE_1M_CONTEXT=1` 주입 | [setup-team.sh](../../setup-team.sh)의 `start_claude_in_pane` |
| rtk | Claude의 Bash `PreToolUse`에 `rtk hook claude` 주입. Codex에는 동일 재작성 훅을 구성하지 않음 | [setup-team.sh](../../setup-team.sh) |
| 중복 종료 신호 억제 | 보고 마커가 있으면 Stop의 미보고 신호 생략. team-lead는 자기 자신에게 종료 신호를 보내지 않음 | `stop_hook_cmd_for_role` |
| 통신·출력 절약 | `say` 큐, 단계별 최종 담당자 보고, 동일 구간 반복 열람 제한 | [메시징 가이드](pane-messaging.md), [AGENTS.md](../../AGENTS.md), [CLAUDE.md](../../CLAUDE.md) |

모델·플러그인 배분은 위 설정 파일을 기준으로 확인한다. 아래 과거 기록의 Opus·developer·designer·researcher와 gstack 배분은 현행 기본값이 아니다.
현재 스킬 배분의 상세는 [스킬·플러그인 가이드](skill-allocation.md), 운영은 [README](../../README.md#운영)를 참고한다.

## 과거 실측·설정 기록

아래 절은 2026-08-06 집계와 2026-08-20 작성 당시의 설명·후속 변경 기록이다.
스킬 개수·플러그인 비용·절감률·모델 배분은 해당 표본과 당시 환경에 한정한다.
‘현재’, ‘이미 적용’ 등의 표현도 그 기록 시점의 상태를 가리킨다.

### 계기: "모델이 바뀌니 bash를 더 쓰는 것 같은데 비용이 늘지 않나"

결론부터: **호출 횟수는 늘지만, 그 증가분의 대부분은 원본이 작은 명령이라
총량 타격이 작다.** 그리고 진짜 비용은 명령 출력이 아니라 입력 쪽에 있다.

### 실측 — rtk 누적 집계

```
Total commands:    2,653
Input tokens:      1.9M
Output tokens:     663.4K
Tokens saved:      1.2M (65.0%)
```

명령별 상위 항목:

| 순위 | 명령                   | 호출 수 | 절약량 | 평균 절약률 |
| ---- | ---------------------- | ------- | ------ | ----------- |
| 1    | `rtk pytest tests/ -q` | 11      | 709.6K | 87.5%       |
| 2    | `rtk grep`             | 671     | 209.8K | 25.8%       |
| 3    | `rtk read`             | 210     | 79.4K  | 14.0%       |
| 4    | `rtk:toml ps aux`      | 6       | 42.6K  | 90.1%       |
| 5    | `rtk ruff check app/`  | 12      | 25.1K  | 85.6%       |

> 재현: `rtk gain`, `rtk gain --history`.
> 위 수치는 2026-08-06 시점 스냅샷이며 누적치라 계속 증가한다.

#### 이 표에서 읽어야 할 것

**절약량과 호출 수는 상관이 없다.** `pytest tests/ -q`는 11번 돌고 709.6K를
아꼈고, `grep`은 671번 돌고 209.8K를 아꼈다. 즉 **출력이 큰 소수의 명령**이
절감의 대부분을 만든다. 테스트 러너·린터·`ps aux` 류가 여기 속한다.

**호출이 잦은 명령은 절약률이 낮다.** `grep` 25.8%, `read` 14.0%. rtk가
압축할 여지가 적은 형태라서다. 그런데 이건 뒤집으면 **원본 자체가 작다**는
뜻이기도 하다. bash 호출이 늘어난 부분이 주로 이 저압축 명령이라면,
절약률이 낮아도 총량에 주는 충격은 제한적이다.

### 진짜 비용은 출력이 아니라 입력

`Input 1.9M vs Output 663K` — 입력이 출력의 약 3배다.

Bash 호출 한 번의 비용은 그 명령의 결과 토큰이 아니라, **그 호출로 턴이 하나
늘어나면서 매번 다시 태워지는 시스템 프롬프트 + 누적 대화**다. `rtk grep`이
671번 실행됐다는 건 그만큼 턴이 늘었다는 뜻이고, 파인 6개면 그 구조가 6벌이다.

따라서 절감의 우선순위는 이렇게 된다.

1. **턴당 고정비를 줄인다** (시스템 프롬프트 다이어트) ← 효과 가장 큼
2. **불필요한 턴 자체를 줄인다** (중복 신호 제거)
3. **명령 출력을 압축한다** (rtk) ← 이미 65% 적용 중

### 당시 적용한 절감 장치

#### 1. 역할별 스킬 제한 — 턴당 고정비

`setup-team.sh` `[4/7]` 섹션.

gstack setup은 스킬 56개를 `~/.claude/skills/`에 전부 깐다. 그 frontmatter는
약 **22.8KB ≈ 5.7K 토큰**이고, 파인이 뜰 때마다 시스템 프롬프트에 들어간다.

- 방치 시: 5.7K 토큰 × 파인 6개 × **매 턴**
- 제한 후: 역할당 3~5개 스킬만 심볼릭 링크

`~/.claude/skills`는 유저 전역이라 파인별로 다르게 만들 수 없다. 그래서
파인마다 `.team/{역할}/.claude/skills`를 만들어 필요한 스킬만 링크하고,
그 디렉터리를 cwd로 claude를 띄우면서 `--setting-sources project`로 전역
스킬을 차단한다. 당시 배분은 아래 기록을, 현행 배분은 [스킬·플러그인 가이드](skill-allocation.md)를 참조한다.

**이 방식으로 줄지 않는 것**(실측 확인됨):

- claude 빌트인 스킬 약 15개 — 설정 소스와 무관하게 항상 로드된다
- `~/.claude/rules/`, `~/.claude/CLAUDE.md` — cwd가 `$HOME` 아래이면
  `--setting-sources project`와 **무관하게** 그대로 로드된다

즉 여기서 실제로 줄어드는 것은 **gstack 스킬 frontmatter와 플러그인·에이전트
정의**다.

##### 전역 규칙 차단은 `$PROJECT_DIR` 위치에 달려 있다

마커를 심고 실측한 결과, `--setting-sources project`의 전역 규칙 차단은
cwd가 홈 밖일 때만 성립한다.

| 파인 cwd     | 플래그 | 전역 규칙 |
| ------------ | ------ | --------- |
| `$HOME` 아래 | 있음   | 로드됨    |
| `$HOME` 밖   | 있음   | 차단됨    |
| `$HOME` 밖   | 없음   | 로드됨    |

파인 cwd는 `$PROJECT_DIR/.team/{역할}`이고 `$PROJECT_DIR`는 실행 인자이므로,
같은 스크립트라도 대상 프로젝트가 어디 있느냐에 따라 결과가 갈린다.

- `~/projects/foo` 등 홈 아래 프로젝트 → 파인이 전역 규칙을 받는다
- `/mnt/c/work/foo` 등 홈 밖 프로젝트 → 파인이 전역 규칙 없이 뜬다

전역 규칙을 항상 차단하려면 `~/.claude/rules/`를 홈 밖으로 옮겨야 하는데,
그건 이 리포 밖의 다른 Claude Code 세션에도 영향을 주므로 하지 않는다.

한편 **스킬·플러그인 차단은 홈 아래에서도 정상 작동**하므로, 홈 아래
프로젝트라고 해서 플래그를 뺄 수는 없다 — 실측상 플래그가 있으면 스킬
11개, 없으면 232개가 실린다.

#### 2. Stop 훅 중복 신호 가드 — 불필요한 턴

`setup-team.sh` `start_claude_in_pane()`, 마커 파일 `$HOME/.cache/team-say/{파인번호}`.

각 파인은 응답이 끝나면 Stop 훅으로 team-lead에 "응답 종료" 신호를 보낸다. 파인이
보고를 잊어도 harness가 훅을 실행하므로 신호는 반드시 나간다.

문제는 파인이 `say`로 본 보고를 **이미 보낸** 경우다. 그러면 team-lead는 같은 건에
대해 보고 1회 + 종료 신호 1회, 총 2턴을 태운다. 그래서 `say`가 마커 파일을
남기고, Stop 훅은 마커가 있으면 신호를 생략하며 마커를 소비(삭제)한다.
보고 없이 끝난 응답에서는 마커가 없으므로 신호가 정상 발송된다.

#### 3. 파인 간 통신에 `say`를 쓰는 것 — 턴 수

`bin/say`. 선택의 근거가 비용에도 걸려 있어 여기 적는다.

먼저 흔한 오해 하나. **`--setting-sources project` 때문에 `say`를 쓰는 것이
아니다.** cross-session messaging(`SendMessage`) 수신은 켜지 않는다 —
권한 확인 없이 도는 파인을 팀 밖 세션이 조종하지 못하게
`crossSessionInbound`를 주입하지 않는다. 팀 안 통신은 `say`로 한다.

실측 비교(파인 조건 재현):

| 항목             | `say`           | `SendMessage`                                      |
| ---------------- | --------------- | -------------------------------------------------- |
| 툴 정의 고정비   | 0 (Bash 재사용) | `ListAgents`는 상시 로드, `SendMessage`는 deferred |
| 스키마 인출      | 없음            | `ToolSearch` 1턴 + 약 2.5KB ≈ **630 tok**          |
| 발신 측 턴       | Bash 1회        | 첫 사용 시 `ToolSearch` + 본 호출로 2턴            |
| 수신 측 오버헤드 | 메시지 텍스트만 | `<cross-session-message>` 태그 + 신뢰 안내문 동반  |

`SendMessage`의 스키마는 파인에서 **deferred로 잡힌다**(실측). 세션마다 첫
사용에 `ToolSearch` 턴이 하나 더 붙는다는 뜻이고, 위 "진짜 비용은 출력이 아니라
입력"의 논리가 그대로 적용된다 — 늘어난 턴마다 시스템 프롬프트와 누적 대화가
다시 태워지고, 파인 6개면 그 구조가 6벌이다.

메시지당 차이는 수백 토큰 수준이라 절대량은 작다. 그래서 **`say`를 쓰는 진짜
이유는 비용이 아니라 기능**이고, 비용은 그 선택을 뒤집지 않는다는 뜻으로만
읽으면 된다. `say`만 가진 것 셋:

1. **작업 완료를 기다리는 큐.** 둘 다 큐는 있으나 대기 기준이 다르다 —
   `SendMessage`는 공식 스키마상 "no busy state; messages enqueue and drain at
   the receiver's next tool round"라 **작업 도중** 도구 호출 사이에 꽂힌다.
   `say`는 상대 파인의 `esc to interrupt`가 사라질 때까지, 즉 **작업이 끝날
   때까지** 기다린다. 긴 작업 중인 파인에 지시가 끼어들지 않는다.
2. **훅에서 발신 가능** — Stop 훅은 셸 스크립트라 도구 호출인 `SendMessage`를
   부를 수단이 없다. 위 "2. Stop 훅 중복 신호 가드"가 `say` 없이는 성립하지
   않는다. **대체 불가는 이 항목뿐이다.**

전송 검증(Enter 누락·파인 오지정 감지)은 `say`에만 있지만 이건 우열이 아니다 —
tmux 타이핑 방식이라서 필요한 보정이고, 도구 호출인 `SendMessage`에는 그런
실패 유형 자체가 없다.

따라서 현행 유지가 맞다 — 파인 간에는 `say`, `SendMessage`는 팀 밖 세션이
특정 파인을 직접 찌를 때만. 두 방식의 기능 차이 전체는 [README의 패널 간 메시지](../../README.md#패널-간-메시지)를 참조한다.

#### 4. team-lead 모델 선택 — 컨텍스트 × 단가

당시 모델 설정은 `MEMBER_MODELS` 배열이었다. 현재 원본은 [team/config.sh](../../team/config.sh)의 `MEMBERS`다.

team-lead는 직접 작업하지 않고 배분·수합만 하지만, **모든 보고가 모이므로 컨텍스트가
가장 빨리 불어나는 파인**이다. 비싼 모델 × 최장 컨텍스트 조합을 피해 Sonnet을
쓰고, 깊은 판단이 필요한 architect만 Opus로 둔다.

#### 5. rtk 출력 압축

`setup-team.sh` `[1/7]` 섹션이 `rtk init -g --auto-patch`로 훅을 등록한다.
평범한 `git status`·`ls`·`cat`은 harness가 `rtk git status` 형태로 재작성하므로
명령 앞에 `rtk`를 직접 붙일 필요는 없다.

단, `--setting-sources project`가 유저 settings.json(훅)까지 끄기 때문에
`start_claude_in_pane()`이 `PreToolUse`(rtk 재작성 훅)를 `--settings`로 **모든
파인에 명시 주입**한다. team-lead도 예외가 아니다 — team-lead는 Stop 훅만 제외된다
(종료 신호의 수신처가 team-lead 자신이라 무한 루프가 되기 때문).

#### 6. 역할별 플러그인 활성화 — 턴당 고정비

`setup-team.sh` `[3/7]` 섹션의 `CLAUDE_PLUGIN_ROLES`, 활성화는 `start_claude_in_pane()`.

caveman·ponytail·serena는 유저 전역 `~/.claude/settings.json`의
`enabledPlugins`로 켜진다. 그런데 파인은 `--setting-sources project`로 뜨는
탓에 이 전역 설정을 통째로 못 읽는다 — **방치하면 세 플러그인이 파인에서
전혀 걸리지 않는다**(실측 확인). 그래서 스킬 제한과 같은 이유로 `--settings`에
`enabledPlugins`·`extraKnownMarketplaces`를 명시 주입한다.

실측 파인당 고정비:

| 플러그인 | 고정비    | 구성                                                                 |
| -------- | --------- | -------------------------------------------------------------------- |
| ponytail | ~2.2K tok | 스킬 frontmatter ~0.9K + SessionStart 주입 ~1.3K                     |
| caveman  | ~3.9K tok | 스킬 frontmatter ~2.8K + SessionStart 주입 ~1.0K                     |
| serena   | ~6K tok   | MCP 툴 정의 30개 (스킬이 없어 `claude plugin details`에는 안 잡힌다) |

배분은 전 파인 일괄이 아니라 역할별 차등이다 — 파인 5개 × 매 턴이라 고정비가
크므로 쓰지 않을 파인에는 주지 않는다는, `[4/7]` 스킬 제한과 동일한 논리다.

- **caveman → 전 파인.** 켠 파인이 아니라 **team-lead가 이득을 회수하는 구조**다 —
  파인 5개가 응답을 압축하면 그 보고가 전부 team-lead 입력으로 들어가기 때문이다
  (team-lead는 모든 보고가 모여 컨텍스트가 가장 빨리 불어나는 파인, 위 "4. team-lead 모델
  선택" 참조). 일부 파인만 켜면 그만큼 team-lead 압축 효과가 샌다.
- **ponytail → developer만.** 사다리 7단 중 2~7단(기존 헬퍼 재사용, 표준
  라이브러리, 네이티브 기능, 설치된 의존성, 한 줄 구현)이 전부 코드 대상이라
  코드를 직접 쓰지 않는 역할에서는 1단 YAGNI만 남는데, 그 한 줄은 역할 지침에
  문장으로 넣는 편이 100배 싸다(고정비 2.2K/호출 대 ~20토큰).
- **serena → developer·code-reviewer만.** 고정비가 가장 크고 용도가 명확히 갈린다.
  team-lead는 코드를 안 쓰고, researcher는 웹 조사, designer는 디자인이 주 업무라
  심볼 단위 코드 탐색이 죽은 무게다. architect도 뺐다 — 설계 시 기존 구조 파악에
  쓸 여지는 있지만 Opus라 토큰 단가가 가장 비싸다.
- **superpowers → enabledPlugins 없음.** `[4/7]`이 플러그인 캐시에서 스킬
  디렉터리를 역할별로 직접 심볼릭 링크하므로 이미 걸려 있다. 여기서 또 켜면
  스킬 16개가 통째로 들어와 `[4/7]`의 선별이 무의미해진다.

**함정 하나— 설정이 아니라 실행 환경이 원인인 실패.** caveman·ponytail의
SessionStart 훅은 `node`로, `bin/log-hook`은 `python3`로 돈다. 이 스크립트가
`export PATH=...`로 만드는 non-interactive 셸에 이 인터프리터가 없으면 훅이
**조용히(non-blocking) 실패**해 해당 파인만 플러그인이 안 걸린 것처럼 보인다
(실측: team-lead 파인에서 재현). 원인은 PATH 보강이 rtk·claude·bun만 챙기고
node·python3를 빠뜨린 것 — 지금은 nvm 최신 버전과 시스템 경로를 함께 넣는다.

#### 7. 멀티 에이전트 파인 토큰 최적화 T1-T6 (`f0320d8`)

researcher가 docs-mcp 실전 로그를 감사하고 architect가 재검증한 실행 작업 목록을
developer가 구현, code-reviewer가 확인한 항목들이다. 근거 문서는
[감사 결과](../architect-review/1_multi-agent-audit-verification.md)와 [실행 목록](../architect-review/2_token-optimization-tasks.md), [T4 실험](../architect-review/3_t4-claude-config-dir-spike.md), [후속 판정](../architect-review/4_config-sh-designer-and-t4-verdict.md)이다.

- **200K 자동 compaction.** `CLAUDE_CODE_DISABLE_1M_CONTEXT`를 전 파인에 적용해
  1M 컨텍스트 대신 200K에서 자동 compaction되게 함. 실측상 200K 초과 턴이 전체
  입력 토큰의 32.6%를 차지했다.
- **번들 스킬 설명문 차단.** `CLAUDE_CODE_DISABLE_BUNDLED_SKILLS`로 dataviz·
  claude-api·artifact-\* 등 번들 스킬 목록 주입을 막는다. "이미 적용된 절감
  장치 1"의 gstack 스킬 제한과 같은 종류의 고정비 절감이지만 대상이 다르다 —
  1은 `~/.claude/skills/`, 이건 claude 빌트인 번들이라 `--setting-sources`와
  무관하게 항상 실렸던 부분이다.
- **세션 내 중복 Read 금지.** CLAUDE.md에 "같은 세션에서 이미 읽은 파일을 다시
  Read하지 않는다"와 "300줄 넘는 파일은 offset/limit으로 필요한 구간만" 규칙을
  추가. 실측상 세션 내 중복 Read가 developer 파인 191회 등, 파인별로 최대
  6.4%까지 차지했다.
- **team-lead 직접 코드 열람 차단.** team-lead 파인에 `permissions.deny`로
  `Bash(tmux send-keys:*)`를 적용하고, `team/roles/team-lead.md`에 직접 `git diff`·`grep`
  금지, `/clear` 주기적 지시 금지 문구를 추가. team-lead가 세션당 27.5k 토큰을 새로
  청구하는 원인이 이 두 습관이었다(당시 역할 지침의 금지 항목).
- **보류.** caveman·ponytail 플러그인을 파인별로 켜고 끄는 건(T7)은 사용자
  개인 설정 판단 영역이라 이 작업에서는 보류했다. 이후 caveman은 전 파인
  상시 활성화로, ponytail은 developer로 스코핑됐다 — 위 "6. 역할별 플러그인
  활성화" 참조.

## 역할 지침에서 분리한 비용 근거

2026-11-10 지침 정리 과정에서 team-lead·code-reviewer 문서의 비용 설명을 이 절로 옮겼다.
아래 수치는 기존 문서의 과거 실측·당시 환경에 대한 기록이며, 이번 정리에서 재측정하지 않았다.

- team-lead의 반복 화면 캡처는 불필요한 입력과 턴을 늘린다. ANSI escape·박스 테두리·스피너를 걸러 실제 텍스트만 보면 당시 기록에서는 출력이 대략 1/3로 줄었다.
- team-lead가 코드 내용을 직접 읽으면 변경 판단을 맡은 architect·code-reviewer와 열람이 중복된다. 과거 실측에서 team-lead의 입력이 architect보다 커진 원인으로 기록됐다.
- 주기적인 `/clear`는 세션을 초기화해 시스템 프롬프트·룰·스킬 목록의 캐시를 다시 생성하게 한다. 기존 기록의 27.5k 토큰과 200K 자동 압축은 당시 세션·설정에 대한 값이다. 역할 지침에는 주기적 `/clear` 금지와 작업 경계에서만 `/compact` 사용이라는 행동만 남긴다.
- 판단이 자명한 코드 품질 지적을 architect에게 경유시키면 불필요한 판단 왕복이 생긴다. 기존 code-reviewer 지침은 이를 왕복 2회로 설명했다. 역할에는 작성자에게 직접 전달하는 분기만 남긴다.
- code-reviewer의 불필요한 승인 사본은 작성자의 수신 턴과 미보고 종료 신호에 따른 team-lead의 추가 턴을 만들 수 있다. 다음 단계 진행에 승인이 필요한 수신자에게만 전달한다는 예외는 유지한다.

## 과거 측정의 한계와 후속 확인

**습관 하나**: Read/Grep 툴 대신 Bash로 `cat`/`grep`을 쓰는 것. rtk가 재작성해
주긴 하지만 전용 툴 대비 이득이 없다. 다만 현재 구조에서 추가로 짜낼 여지는
크지 않다.

**측정의 한계**: `rtk gain`은 **누적치라 모델 교체 전후를 구분하지 못한다.**
"모델을 바꾸고 나서 실제로 늘었나"를 확인하려면 `rtk gain --history`를 교체
시점 기준으로 잘라 세는 별도 집계가 필요하다. 현재는 구현하지 않았다.

## 참고

- 현행 운영: [README](../../README.md#운영)
- 통신과 보고: [패널 메시징 가이드](pane-messaging.md)
- 배분 근거: [스킬·플러그인 가이드](skill-allocation.md)
- 과거 변경: `f0320d8`(T1-T6), `6acb8b9`(당시 caveman·ponytail 배분)
