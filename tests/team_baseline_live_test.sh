#!/bin/bash
# 실모델 기준선 실행 스크립트의 판정 함수를 합성 입력으로 검증한다. 실모델·tmux를 쓰지 않는다.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
live="$repo_dir/tests/team_baseline_live.sh"
test_dir="$(mktemp -d)"
trap 'chmod -R u+rwx "$test_dir" 2>/dev/null; rm -rf "$test_dir"' EXIT
fail() { printf '실패: %s\n' "$*" >&2; exit 1; }

# 스크립트 전체를 실행하지 않고 판정 함수와 역할 구성만 가져온다.
eval "$(grep -E '^(SESSION|ROLES)=' "$live")"
for name in judge_outcome review_verdict_seen scan_hits confinement_ok team_env; do
    eval "$(sed -n "/^${name}() {\$/,/^}\$/p" "$live")"
    declare -F "$name" >/dev/null || fail "함수 없음: $name"
done

# ── 1. 승인 판정: 명시적 reviewer 판정 없이는 approved가 아니다 ──
expect() {
    # 사용법: expect <기대 결과> work_ok needs_review reviewed verdict signaled
    local want="$1" got; shift
    got="$(judge_outcome "$@")"
    [ "$got" = "$want" ] || fail "judge_outcome $* → $got (기대 $want)"
}
expect approved            1 1 1 1 1
expect approval_unverified 1 1 1 0 1   # reviewer 턴 종료 + lead 완료만으로는 승인 미확인
expect approval_unverified 1 1 1 1 0   # lead 완료 신호 없음
expect collected           1 1 0 0 1   # reviewer가 돌지 않음
expect collected           1 1 0 1 1   # 판정 문구가 있어도 reviewer 턴 종료가 없으면 승인 아님
expect collected           1 0 0 0 1   # 리뷰가 없는 유형
expect failed              0 1 1 1 1

screen_ok=$'• Reviewed calc.py.\n\n• REVIEW-VERDICT: APPROVED\n'
printf '%s' "$screen_ok" | review_verdict_seen || fail '판정 줄을 못 찾음'
printf '%s' 'REVIEW-VERDICT: APPROVED' | review_verdict_seen || fail '접두사 없는 판정 줄을 못 찾음'
# 지시문 인용·요청 변경·부분 일치는 승인이 아니다.
printf '%s' '› [baseline:ab:cd] when you approve print the line REVIEW-VERDICT: APPROVED' | review_verdict_seen && fail '인용된 지시를 판정으로 봄'
printf '%s' '• REVIEW-VERDICT: CHANGES_REQUESTED' | review_verdict_seen && fail '변경 요청을 승인으로 봄'
printf '%s' '• REVIEW-VERDICT: APPROVED?' | review_verdict_seen && fail '부분 일치를 승인으로 봄'

# ── 2. 격리 검사: 실제 Codex 역할 홈과 say 임시 상태만 허용, 검사 오류는 실패 ──
tag=ZZBLfixture0001
new_case() {
    # 표본 하나의 실행 디렉터리와 운영 홈 대역을 새로 만든다.
    rm -rf "$test_dir/c"; mkdir -p "$test_dir/c"
    run="$test_dir/c/run" ORIG_HOME="$test_dir/c/orig"
    mkdir -p "$run/project/.team/architect/.codex-home/sessions" "$run/project/.team/reviewer/.codex-home" \
        "$run/project/.team/backend" "$run/project/.team/_assets/codex-home" "$run/home/.codex" \
        "$run/queue" "$run/say" "$ORIG_HOME/.claude" "$ORIG_HOME/.codex" "$CLAUDE_TMP"
    printf 'x\n' > "$run/events.jsonl"
    printf '{}' > "$ORIG_HOME/.claude.json"
    echo "$tag" > "$run/project/.team/architect/.codex-home/sessions/rollout.jsonl"
    echo "$tag" > "$run/project/.team/reviewer/.codex-home/state.sqlite"
    echo "$tag" > "$run/queue/_0__1"
}
CLAUDE_TMP="$test_dir/c/claude-tmp"
conf() { confinement_ok "$tag" > /dev/null 2>"$test_dir/err"; }

new_case; conf || fail "허용 위치만 있는데 실패: $(cat "$test_dir/err")"
out="$(confinement_ok "$tag" 2>/dev/null)"
[ "$out" = "codex_home=2 transient=1" ] || fail "위치별 건수 출력: $out"
grep -qF "$tag" "$test_dir/err" && fail '진단에 표본 태그가 남음'

for bad in project/calc.py project/docs/div-zero.md project/.team/backend/x project/.team/_assets/codex-home/x \
           home/.codex/history.jsonl busy/_0__1 events.jsonl ../claude-tmp/x/tasks/a.output; do
    new_case; mkdir -p "$(dirname "$run/$bad")"; echo "$tag" > "$run/$bad"
    conf && fail "허용 밖 위치를 통과: $bad"
    grep -qF "$tag" "$test_dir/err" && fail "진단에 표본 태그가 남음: $bad"
done
for bad in .claude/projects/x.jsonl .codex/sessions/x.jsonl .claude.json; do
    new_case; mkdir -p "$(dirname "$ORIG_HOME/$bad")"; echo "$tag" > "$ORIG_HOME/$bad"
    conf && fail "운영 홈 검출을 통과: $bad"
done

# 읽을 수 없는 파일은 검사 불가이므로 허용 위치 안이라도 실패한다(root는 권한을 무시하므로 건너뛴다).
if [ "$(id -u)" != 0 ]; then
    new_case; echo other > "$run/project/.team/architect/.codex-home/locked"; chmod 000 "$run/project/.team/architect/.codex-home/locked"
    conf && fail '검사 오류(읽기 불가)를 무시함'
    new_case; chmod 000 "$ORIG_HOME/.codex"
    conf && fail '운영 홈 검사 오류를 무시함'
fi
# 없는 운영 경로는 오류가 아니다.
new_case; rm -rf "$ORIG_HOME/.codex" "$ORIG_HOME/.claude.json"; conf || fail "없는 운영 경로를 오류로 봄: $(cat "$test_dir/err")"

# 상속된 CODEX_HOME 등은 운영 오버라이드를 검사 대상에 넣는다.
new_case; ORIG_CODEX="$test_dir/c/opcodex"; mkdir -p "$ORIG_CODEX"; echo "$tag" > "$ORIG_CODEX/rollout.jsonl"
conf && fail '상속된 운영 CODEX_HOME 검출을 통과'
ORIG_CODEX=""

# ── 3. 실행 환경: 상속된 공급자 홈 오버라이드를 표본 홈으로 고정한다 ──
(
    run="$test_dir/envrun"
    export CODEX_HOME=/op/codex CLAUDE_CONFIG_DIR=/op/claude TMUX=/op/sock,1,0
    team_env
    [ "$CODEX_HOME" = "$run/home/.codex" ] || fail "CODEX_HOME 고정 안 됨: $CODEX_HOME"
    [ -z "${CLAUDE_CONFIG_DIR+x}" ] || fail "상속된 CLAUDE_CONFIG_DIR이 남음: $CLAUDE_CONFIG_DIR"
    [ "$HOME" = "$run/home" ] && [ -z "${TMUX:-}" ] || fail 'HOME·TMUX 격리'
    [ "$(bash -c 'echo "$CODEX_HOME ${CLAUDE_CONFIG_DIR:-$HOME/.claude}"')" = "$run/home/.codex $run/home/.claude" ] || fail '자식 프로세스에 고정값이 안 넘어감'
)

echo "team_baseline_live_test: ok"
