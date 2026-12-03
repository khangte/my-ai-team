#!/bin/bash
# 격리 실모델 기준선: 표본마다 새 HOME·CODEX_HOME·합성 프로젝트로 setup-team.sh를 띄우고 작업 하나를 측정한다.
# 실모델 비용이 들므로 CI에서 돌지 않도록 이름에 _test를 붙이지 않는다. lead가 승인한 표본 수만 실행한다.
#
# 사용법:
#   tests/team_baseline_live.sh init                       # RUN_DIR을 만들고 경로를 출력한다
#   tests/team_baseline_live.sh sample RUN_DIR CASE WARMTH  # CASE: small_change|read_only|design_review, WARMTH: cold|warm
#   tests/team_baseline_live.sh summarize RUN_DIR           # RUN_DIR/summary.md 생성
#
# 격리·정리 규칙:
# - 인증은 접근 토큰만 넘긴다. 갱신 토큰을 복사하지 않아 운영 로그인을 회전시키지 않는다.
# - Claude는 CLAUDE_CODE_SKIP_PROMPT_HISTORY=1로 본문을 저장하지 않는다.
# - Codex 본문은 표본별 임시 CODEX_HOME(프로젝트·HOME 아래) 안에서만 허용하고, 표본이 끝나면 프로세스를 멈추고 지운다.
# - 표본 식별 문자열이 허용 위치 밖(기록·Claude 디렉터리·운영 홈)에서 발견되거나 삭제가 확인되지 않으면 2로 끝난다.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tool="$repo_dir/lib/team-baseline.py"
SESSION=blive
ROLES=("lead|claude-sonnet-5-5|high" "architect|gpt-6.2-sol|high" "backend|claude-opus-5-5|medium" "reviewer|gpt-6.2-sol|medium")
SAMPLE_TIMEOUT="${SAMPLE_TIMEOUT:-1500}"
QUIET_SECONDS=20
IDLE_GIVEUP="${IDLE_GIVEUP:-180}"

die() { echo "team_baseline_live: $*" >&2; exit 2; }
hex() { od -An -tx1 -N16 /dev/urandom | tr -d ' \n'; }

cmd_init() {
    local run; run="$(mktemp -d /tmp/blive.XXXXXX)"; chmod 700 "$run"
    python3 -I - "$run" "$SESSION" "$(git -C "$repo_dir" rev-parse --short HEAD)" \
        "$(claude --version | awk '{print $1}')" "$(codex --version | awk '{print $NF}')" "${ROLES[@]}" <<'PY'
import json, os, sys
run, session, rev, cv, xv, *roles = sys.argv[1:]
out = []
for r in roles:
    role, model, effort = r.split("|")
    claude = model.startswith("claude-")
    out.append({"role": role, "provider": "claude" if claude else "codex", "cli_version": cv if claude else xv,
                "model": model, "effort": effort, "auth_mode": "oauth_access_token" if claude else "chatgpt_access_token"})
spec = {"kind": "live", "revision": rev, "project": f"{run}/project", "session_name": session,
        "tmux_socket": f"{run}/tmux/tmux-{os.getuid()}/default", "roles": out}
fd = os.open(f"{run}/run.json", os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
os.write(fd, json.dumps(spec).encode()); os.close(fd)
PY
    echo "$run"
}

make_project() {
    # 합성 프로젝트: 매 표본 같은 내용·같은 커밋 해시가 되도록 작성자·시각을 고정한다.
    local p="$1"
    mkdir -p "$p/team"
    cat > "$p/calc.py" <<'EOF'
"""Tiny arithmetic helpers used by the baseline workloads."""


def add(a, b):
    return a + b


def sub(a, b):
    return a - b


def mul(a, b):
    return a * b


def div(a, b):
    return a / b
EOF
    cat > "$p/test_calc.py" <<'EOF'
import unittest

import calc


class CalcTest(unittest.TestCase):
    def test_add(self):
        self.assertEqual(calc.add(2, 3), 5)

    def test_sub(self):
        self.assertEqual(calc.sub(5, 3), 2)


if __name__ == "__main__":
    unittest.main()
EOF
    printf '# calc\n\nSynthetic sample project. Run tests with `python3 -m unittest`.\n' > "$p/README.md"
    git -C "$p" init -q
    git -C "$p" add calc.py test_calc.py README.md
    GIT_AUTHOR_NAME=baseline GIT_AUTHOR_EMAIL=baseline@example.invalid GIT_COMMITTER_NAME=baseline \
        GIT_COMMITTER_EMAIL=baseline@example.invalid GIT_AUTHOR_DATE=2026-12-03T00:00:00Z \
        GIT_COMMITTER_DATE=2026-12-03T00:00:00Z git -C "$p" commit -qm 'synthetic baseline project'
    # 팀 구성은 프로젝트 파일이 저장소 기본값을 대신한다. 플러그인·스킬 설치는 끈다(네트워크 설치 없이 기동).
    { echo "SESSION=$SESSION"; printf '%s\n' "${ROLES[@]}"; } > "$p/team/members.conf"
    cat > "$p/team/config.claude.sh" <<'EOF'
declare -A CLAUDE_PLUGIN_MARKETPLACES=()
declare -A CLAUDE_PLUGIN_ROLES=()
declare -A CLAUDE_SUPERPOWERS_SKILL_SETS=()
declare -A CLAUDE_GSTACK_SKILL_SETS=()
EOF
    cat > "$p/team/config.codex.sh" <<'EOF'
declare -A CODEX_PLUGIN_ROLES=()
CODEX_PLAYWRIGHT_ROLES=""
declare -A CODEX_SUPERPOWERS_SKILL_SETS=()
declare -A CODEX_GSTACK_SKILL_SETS=()
EOF
}

make_home() {
    # 접근 토큰만 담은 격리 HOME. Claude 토큰은 파일이 아니라 환경변수로 넘긴다.
    local home="$1" proj="$2"
    mkdir -p -m 700 "$home" "$home/.claude" "$home/.codex"
    python3 -I - "$home" "$proj" <<'PY'
import datetime, json, os, sys
home, proj = sys.argv[1:]
def w(path, data):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600); os.write(fd, data.encode()); os.close(fd)
a = json.load(open(os.path.join(os.environ["ORIG_CODEX"], "auth.json")))
a["tokens"]["refresh_token"] = ""
a["last_refresh"] = datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z")
w(f"{home}/.codex/auth.json", json.dumps(a))
w(f"{home}/.codex/config.toml", '[history]\npersistence = "none"\n')
w(f"{home}/.claude.json", json.dumps({"hasCompletedOnboarding": True, "theme": "dark",
    "projects": {proj: {"hasTrustDialogAccepted": True, "hasCompletedProjectOnboarding": True}}}))
PY
}

task_text() {
    # 유형별 고정 지시. 표본 간 달라지는 것은 식별 접두사·작업 ID·표본 태그뿐이다.
    local case="$1" tid="$2" tag="$3" body
    case "$case" in
        small_change) body="Small code change: add a function clamp(x, lo, hi) to calc.py that returns x limited to the range [lo, hi], and add a unit test for it in test_calc.py (run python3 -m unittest). Route: backend implements, reviewer does an independent code review, fixes until approved." ;;
        read_only) body="Read-only investigation, do not modify any files: have backend find which functions in calc.py have no unit test in test_calc.py and report the function names back to you." ;;
        design_review) body="Design with review, no code changes: have architect write a short design note docs/div-zero.md proposing how calc.div should handle division by zero, then have reviewer review the note; architect revises until reviewer approves." ;;
    esac
    printf '%s Sample tag %s. Every say message you or teammates send for this task must start with [baseline:$(od -An -tx1 -N16 /dev/urandom | tr -d %s):%s] inside double quotes so the shell fills a fresh id. When reviewer approves, reviewer prints the line REVIEW-VERDICT: APPROVED in its own output. When the whole task is finished, print the line BASELINE-COMPLETE.' \
        "$body" "$tag" "' \\n'" "$tid"
}

team_env() {
    # 실험 소켓·상태 경로만 쓰도록 실행 환경을 고정한다.
    unset TMUX TMUX_PANE
    unset PROJECT_ARG
    export PROJECT_DIR="$run/project" HOME="$run/home" TMUX_TMPDIR="$run/tmux" TEAM_BASELINE_DIR="$run" \
        SAY_BUSY_DIR="$run/busy" SAY_REPORT_DIR="$run/say" SAY_QUEUE_DIR="$run/queue" \
        CLAUDE_CODE_SKIP_PROMPT_HISTORY=1
    # 상속된 공급자 홈 오버라이드는 운영 인증·저장소로 이어지므로 표본 홈으로 고정한다.
    # Claude는 CLAUDE_CONFIG_DIR이 있으면 .claude.json도 그 안에서 찾으므로 값을 주지 않고 지워 기본값($HOME/.claude)을 쓰게 한다.
    export CODEX_HOME="$run/home/.codex"
    unset CLAUDE_CONFIG_DIR
}

all_idle() {
    # 모든 역할의 마지막 턴이 종료(또는 중단)됐고 대기 큐가 비어 있으면 0.
    # busy 표시는 쓰지 않는다: 짧은 Codex 턴 뒤 busy 표시가 남는 경우가 있어(준비 턴에서 관측) 기록된 턴 사건으로 판단한다.
    local f
    for f in "$run/queue"/*; do [ -f "$f" ] || continue; [[ "$f" == *.lock ]] && continue; [ -s "$f" ] && return 1; done
    python3 -I - "$run/events.jsonl" <<'PY'
import json, sys
last = {}
for line in open(sys.argv[1]):
    try: r = json.loads(line)
    except ValueError: continue
    if r.get("event") in ("turn_started", "turn_stopped", "turn_interrupted") and r.get("role"):
        last[r["role"]] = r["event"]
sys.exit(1 if "turn_started" in last.values() else 0)
PY
}

lead_complete() {
    # 화면은 메모리에서만 확인하고 파일에 남기지 않는다.
    tmux capture-pane -t "$SESSION:0.0" -p -S -200 2>/dev/null | grep -q '^[[:space:]⏺•]*BASELINE-COMPLETE[[:space:]]*$'
}

review_verdict_seen() {
    # 표준입력(reviewer 파인 화면, 메모리 전용)에 승인 판정 줄이 단독으로 있으면 0. 인용·부분 일치는 승인이 아니다.
    grep -qE '^[[:space:]⏺•]*REVIEW-VERDICT: APPROVED[[:space:]]*$'
}

judge_outcome() {
    # 사용법: judge_outcome <작업물 충족> <리뷰 필요> <reviewer 턴 종료> <reviewer 승인 판정> <lead 완료 신호> (각 0|1)
    # approved는 reviewer 자신의 명시적 판정과 lead 완료 신호가 모두 있어야 한다. 턴 종료만으로 승인을 추론하지 않는다.
    local work="$1" needs="$2" reviewed="$3" verdict="$4" signaled="$5"
    if [ "$work" != 1 ]; then echo failed
    elif [ "$needs" != 1 ] || [ "$reviewed" != 1 ]; then echo collected
    elif [ "$verdict" = 1 ] && [ "$signaled" = 1 ]; then echo approved
    else echo approval_unverified; fi
}

role_stopped_since() {
    # 지정 역할의 turn_stopped가 기준 시각 이후 있었으면 0. 메타데이터만 읽는다.
    python3 -I - "$run/events.jsonl" "$1" "$2" <<'PY'
import json, sys
path, role, since = sys.argv[1], sys.argv[2], int(sys.argv[3])
for line in open(path):
    try: r = json.loads(line)
    except ValueError: continue
    if r.get("event") == "turn_stopped" and r.get("role") == role and r.get("mono_ns", 0) >= since: sys.exit(0)
sys.exit(1)
PY
}

stop_and_wipe() {
    # 실험 tmux를 멈추고 남은 실험 프로세스를 끝낸 뒤 표본 디렉터리를 지우고 삭제를 확인한다.
    local p d left=""
    tmux kill-server 2>/dev/null || true
    sleep 2
    for p in $(pgrep -u "$(id -u)" || true); do
        [ "$p" != $$ ] && [ "$p" != "$BASHPID" ] || continue
        d="$(readlink "/proc/$p/cwd" 2>/dev/null || true)"
        if [[ "$d" == "$run/"* ]] || { tr '\0' '\n' < "/proc/$p/environ"; } 2>/dev/null | grep -qxF "HOME=$run/home"; then
            kill "$p" 2>/dev/null || true; left+=" $p"
        fi
    done
    [ -z "$left" ] || sleep 2
    for p in $left; do kill -0 "$p" 2>/dev/null && kill -9 "$p" 2>/dev/null || true; done
    rm -rf "$run/home" "$run/project" "$run/tmux" "$run/busy" "$run/say" "$run/queue"
    for d in /tmp/claude-"$(id -u)"/*"${run//[^0-9A-Za-z]/-}"*; do [ -e "$d" ] && rm -rf "$d"; done
    for d in home project tmux busy say queue; do [ ! -e "$run/$d" ] || return 1; done
    ! compgen -G "/tmp/claude-$(id -u)/*${run//[^0-9A-Za-z]/-}*" >/dev/null || return 1
    for p in $(pgrep -u "$(id -u)" || true); do
        [[ "$(readlink "/proc/$p/cwd" 2>/dev/null || true)" == "$run/"* ]] && return 1
    done
    return 0
}

scan_hits() {
    # 사용법: scan_hits <태그> <경로>... — 태그가 든 파일 경로를 출력한다. 없는 경로는 건너뛴다.
    # 읽기 오류·시간 초과는 "없음"으로 볼 수 없으므로 1을 반환한다. FIFO·소켓은 읽지 않는다.
    local tag="$1" p rc=0 paths=()
    shift
    for p in "$@"; do [ -e "$p" ] && paths+=("$p"); done
    [ "${#paths[@]}" -gt 0 ] || return 0
    timeout 300 grep -rlaF -D skip -- "$tag" "${paths[@]}" || rc=$?
    [ "$rc" -le 1 ]
}

confinement_ok() {
    # 표본 태그가 허용 위치 밖에 있거나 검사 자체가 실패하면 1. 성공 시 위치 분류별 건수만 출력한다.
    # 허용: 실제 Codex 역할 홈(TEAM_SKILLS_ROOT/<역할>/.codex-home)과 say 임시 상태(queue·say). 합성 프로젝트 작업물은 허용하지 않는다.
    local tag="$1" hits h r ok bad=0 codex=0 transient=0 homes=()
    for r in "${ROLES[@]}"; do [[ "$r" == *"|claude-"* ]] || homes+=("$run/project/.team/${r%%|*}/.codex-home/"); done
    hits="$(scan_hits "$tag" "$run" "${CLAUDE_TMP:-/tmp/claude-$(id -u)}")" || { echo "격리 검사 실패(실행 디렉터리 읽기 오류)" >&2; return 1; }
    while IFS= read -r h; do
        [ -n "$h" ] || continue
        ok=0
        for r in "${homes[@]}"; do [[ "$h" == "$r"* ]] && { ok=1; codex=$((codex + 1)); break; }; done
        [ "$ok" = 1 ] || { [[ "$h" == "$run/queue/"* || "$h" == "$run/say/"* ]] && ok=1 && transient=$((transient + 1)); }
        [ "$ok" = 1 ] || { printf '허용 밖: %s\n' "${h/#$run/RUN}" >&2; bad=1; }
    done <<< "$hits"
    [ "$bad" = 0 ] || return 1
    hits="$(scan_hits "$tag" "$ORIG_HOME/.claude" "$ORIG_HOME/.claude.json" "$ORIG_HOME/.codex" "${ORIG_CODEX:-}" "${ORIG_CLAUDE:-}")" || { echo "격리 검사 실패(운영 홈 읽기 오류)" >&2; return 1; }
    if [ -n "$hits" ]; then echo "운영 홈에서 표본 태그 검출: $(printf '%s\n' "$hits" | wc -l)건" >&2; return 1; fi
    echo "codex_home=$codex transient=$transient"
}

cmd_sample() {
    run="$1" case="$2" warmth="$3"
    [ -f "$run/run.json" ] || die "RUN_DIR 없음"
    case "$case" in small_change|read_only|design_review) ;; *) die "CASE 오류" ;; esac
    case "$warmth" in cold|warm) ;; *) die "WARMTH 오류" ;; esac
    for d in home project tmux busy say queue; do [ ! -e "$run/$d" ] || die "이전 표본 잔여물: $d"; done
    ORIG_HOME="$HOME"
    # 운영 공급자 홈: 오버라이드가 있으면 그것이 실제 인증·저장 위치다. 토큰 원본과 격리 검사 대상으로 쓴다.
    export ORIG_CODEX="${CODEX_HOME:-$HOME/.codex}" ORIG_CLAUDE="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
    local claude_token tag tid mid since start pass=1 outcome waited quiet before_calc before_test
    claude_token="$(python3 -I -c 'import json,os;print(json.load(open(os.path.join(os.environ["ORIG_CLAUDE"], ".credentials.json")))["claudeAiOauth"]["accessToken"])')"
    mkdir -m 700 "$run/project" "$run/tmux" "$run/busy" "$run/say" "$run/queue"
    make_project "$run/project"
    make_home "$run/home" "$run/project"
    before_calc="$(sha256sum < "$run/project/calc.py")"; before_test="$(sha256sum < "$run/project/test_calc.py")"
    team_env
    export CLAUDE_CODE_OAUTH_TOKEN="$claude_token"; unset claude_token
    trap 'stop_and_wipe || true' EXIT

    # 기동 화면은 파일에 남기지 않는다. 실패 여부만 본다.
    if ! (cd "$run/project" && bash "$repo_dir/setup-team.sh" "$run/project" < /dev/null > "${SETUP_LOG:-/dev/null}" 2>&1); then
        echo "기동 실패" >&2; pass=0
    fi
    unset CLAUDE_CODE_OAUTH_TOKEN
    tid="$(hex)"; tag="ZZBL$(od -An -tx1 -N8 /dev/urandom | tr -d ' \n')"
    if [ "$pass" = 1 ] && [ "$warmth" = warm ]; then
        # 준비 턴: 표본 전에 모든 파인이 한 턴씩 끝내게 한다. 접두사가 없어 표본 집계에 섞이지 않는다.
        for r in "${ROLES[@]}"; do "$repo_dir/bin/say" "$SESSION:${r%%|*}" "Warm-up: reply with only ok." 2>/dev/null || true; done
        waited=0; sleep 5
        until all_idle || [ "$waited" -ge 300 ]; do sleep 3; waited=$((waited + 3)); done
        sleep 3
    fi
    if [ "$pass" = 1 ]; then
        since="$(python3 -I -c 'import time;print(time.monotonic_ns())')"
        python3 -I "$tool" record "$run" task_started task_id="$tid" case_type="$case" warmth="$warmth"
        mid="$(hex)"
        "$repo_dir/bin/say" "$SESSION:lead" "[baseline:$mid:$tid] $(task_text "$case" "$tid" "$tag")" 2>/dev/null || true
        start=$SECONDS; quiet=0; idle=0; outcome=timed_out; signaled=1
        while [ $((SECONDS - start)) -lt "$SAMPLE_TIMEOUT" ]; do
            sleep 5
            if all_idle; then idle=$((idle + 5)); else idle=0; fi
            if [ "$idle" -gt 0 ] && lead_complete; then quiet=$((quiet + 5)); else quiet=0; fi
            [ "$quiet" -ge "$QUIET_SECONDS" ] && { outcome=done; break; }
            # 완료 신호 없이 모든 파인이 오래 유휴면 더 진행될 일이 없으므로 파일 상태로 판정한다.
            [ "$idle" -ge "$IDLE_GIVEUP" ] && { outcome=done; signaled=0; break; }
        done
        if [ "$outcome" = done ]; then
            # 결과 판정: 파일 상태·메타데이터와 reviewer 파인의 판정 줄(메모리에서만 확인)만 본다.
            local work=0 needs=1 reviewed=1 verdict=0 rpane
            role_stopped_since reviewer "$since" || reviewed=0
            rpane="$(tmux list-panes -t "$SESSION:0" -F '#{pane_index} #{@role}' | awk '$2 == "reviewer" {print $1}')"
            tmux capture-pane -t "$SESSION:0.${rpane:-3}" -p -S -400 2>/dev/null | review_verdict_seen && verdict=1
            case "$case" in
                small_change)
                    grep -q 'def clamp' "$run/project/calc.py" && (cd "$run/project" && python3 -I -m unittest -q > /dev/null 2>&1) && work=1 ;;
                read_only)
                    needs=0
                    [ "$(sha256sum < "$run/project/calc.py")" = "$before_calc" ] && [ "$(sha256sum < "$run/project/test_calc.py")" = "$before_test" ] &&
                        tmux capture-pane -t "$SESSION:0.0" -p -S -200 | grep -q 'mul' &&
                        tmux capture-pane -t "$SESSION:0.0" -p -S -200 | grep -q 'div' && work=1 ;;
                design_review)
                    [ -s "$run/project/docs/div-zero.md" ] && [ "$(sha256sum < "$run/project/calc.py")" = "$before_calc" ] && work=1 ;;
            esac
            outcome="$(judge_outcome "$work" "$needs" "$reviewed" "$verdict" "$signaled")"
        fi
        python3 -I "$tool" record "$run" task_finished task_id="$tid" outcome="$outcome"
        echo "sample $case $warmth: $outcome ($((SECONDS - start))s, lead signal=$signaled)"
    fi

    local conf=0 wipe=0 where=""
    where="$(confinement_ok "$tag")" || conf=1
    stop_and_wipe || wipe=1
    trap - EXIT
    export HOME="$ORIG_HOME"
    [ "$conf" = 0 ] || die "격리 위반: 표본 태그가 허용 위치 밖에서 검출됨"
    [ "$wipe" = 0 ] || die "정리 실패: 표본 디렉터리나 프로세스가 남음"
    # 정리 후 운영 홈 재확인(삭제 뒤 늦게 쓰인 경우 포함).
    confinement_ok "$tag" > /dev/null || die "격리 위반(정리 후)"
    echo "confinement ok ($where), wiped"
    [ "$pass" = 1 ] || exit 1
}

case "${1:-}" in
    init) cmd_init ;;
    sample) [ $# -eq 4 ] || die "사용법: sample RUN_DIR CASE WARMTH"; cmd_sample "$2" "$3" "$4" ;;
    summarize) [ $# -eq 2 ] || die "사용법: summarize RUN_DIR"; (umask 077; python3 -I "$tool" summarize "$2" > "$2/summary.md"); echo "$2/summary.md" ;;
    *) die "사용법: init | sample RUN_DIR CASE WARMTH | summarize RUN_DIR" ;;
esac
