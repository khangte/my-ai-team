#!/bin/bash
# bin/codex-worker를 가짜 codex로 검사한다. 실제 Codex, tmux, 네트워크를 쓰지 않는다.
set -euo pipefail
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
t="$(mktemp -d)"
trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# 가짜 codex: 인자, 환경, 표준 입력을 남기고 thread 이벤트와 마지막 응답을 쓴 뒤 화면 파일을 고친다.
mkdir -p "$t/bin"
cat > "$t/bin/codex" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" > "$FAKE_OUT/args"
env > "$FAKE_OUT/env"
cat > "$FAKE_OUT/stdin"
last=""; prev=""
for a in "$@"; do [ "$prev" != -o ] || last="$a"; prev="$a"; done
echo '{"type":"thread.started","thread_id":"th-1"}'
printf 'spec: docs/ui/s.md\n' > "$last"
mkdir -p docs/ui .team/codex-worker/.codex-home/sessions; echo spec > docs/ui/s.md; echo x > .team/codex-worker/.codex-home/sessions/r.jsonl
exit "${FAKE_EXIT:-0}"
EOF
# 가짜 tmux: 호출 파인의 @role만 돌려준다.
printf '#!/bin/bash\necho "$FAKE_ROLE"\n' > "$t/bin/tmux"
chmod +x "$t/bin/codex" "$t/bin/tmux"
export FAKE_OUT="$t/out" CODEX_WORKER_BIN="$t/bin/codex" CODEX_HOME="$t/base" PATH="$t/bin:$PATH"
mkdir -p "$FAKE_OUT" "$t/base"; echo '{}' > "$t/base/auth.json"

p="$t/proj"; mkdir "$p"; git -C "$p" init -q; echo '<button>Save</button>' > "$p/index.html"
git -C "$p" add .; git -C "$p" -c user.email=t@t -c user.name=t commit -qm init
printf '.team/\n' >> "$p/.git/info/exclude"
echo 'pre-existing' > "$p/notes.txt"   # 실행 전부터 있던 변경은 워커 변경으로 세지 않는다.

# ① 정의의 모델, 추론, 샌드박스를 명시 인자로 넘기고 승인을 묻지 않는다. 프로젝트 루트에서 돈다.
cd "$p"
out="$(TMUX=x TMUX_PANE=%1 FAKE_ROLE=team-lead SAY_BUSY_DIR=/s CLAUDECODE=1 \
    "$repo_dir/bin/codex-worker" hybrid-ui-designer --task UI1 --brief - <<< 'Spec path: docs/ui/s.md')" || fail "① 실행 실패: $out"
args="$(tr '\n' ' ' < "$FAKE_OUT/args")"
for want in 'exec ' '-m gpt-6.3-astra ' '-c model_reasoning_effort=medium ' '-s workspace-write ' "-C $p " '--json ' 'approval_policy="never"'; do
    [[ "$args" == *"$want"* ]] || fail "① 인자에 $want 없음: $args"
done
[[ "$args" != *danger* ]] || fail "① 샌드박스를 끔: $args"
# ② 분리: 파인 주소와 say 상태를 지우고, 별도 CODEX_HOME, 워커 표시, 커밋 차단 git을 둔다.
! grep -qE '^(TMUX|TMUX_PANE|SAY_BUSY_DIR|CLAUDECODE)=' "$FAKE_OUT/env" || fail "② 파인 환경이 워커에 남음"
grep -qx "CODEX_HOME=$p/.team/codex-worker/.codex-home" "$FAKE_OUT/env" || fail '② 워커 전용 CODEX_HOME 아님'
grep -qx 'TEAM_WORKER=hybrid-ui-designer' "$FAKE_OUT/env" || fail '② TEAM_WORKER 없음'
grep -q "^PATH=$repo_dir/bin/guard:" "$FAKE_OUT/env" || fail '② 커밋 차단 git이 PATH 앞에 없음'
[ "$(readlink "$p/.team/codex-worker/.codex-home/auth.json")" = "$t/base/auth.json" ] || fail '② 인증 연결 없음'
grep -qx 'enabled = false' "$p/.team/codex-worker/.codex-home/config.toml" || fail '② 워커 홈 플러그인 끔 없음'
grep -q '^나는 하이브리드 team-lead가 codex-worker로 실행한 Codex UI 설계 워커다' "$FAKE_OUT/stdin" && grep -q '^Task: UI1. Worker: hybrid-ui-designer' "$FAKE_OUT/stdin" \
    && grep -qx 'Spec path: docs/ui/s.md' "$FAKE_OUT/stdin" || fail '② 지침과 요청이 프롬프트에 없음'
# ③ 실행 기록: 바뀐 경로는 워커가 쓴 것만이고(.team, 기존 변경 제외), thread_id와 로그 경로를 남긴다.
rec="$(tail -1 "$p/.git/team-workers/UI1.jsonl")"
python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); assert r["changed"]==["docs/ui/s.md"], r["changed"]; assert r["thread_id"]=="th-1"; assert r["model"]=="gpt-6.3-astra" and r["exit"]==0
import os; assert os.path.isfile(r["log"]) and os.path.isfile(r["last_message"])' "$rec" || fail "③ 기록 이상: $rec"
grep -q '^changed: docs/ui/s.md$' <<< "$out" && grep -q '^spec: docs/ui/s.md$' <<< "$out" || fail "③ 출력에 변경과 마지막 응답 없음: $out"

# ④ 워커의 종료 코드를 그대로 돌려주고 실패도 기록한다.
rc=0; FAKE_EXIT=3 "$repo_dir/bin/codex-worker" hybrid-ui-designer --task UI1 --brief - <<< x > /dev/null || rc=$?
[ "$rc" = 3 ] || fail "④ 종료 코드 $rc"
[ "$(grep -c '"exit": 3' "$p/.git/team-workers/UI1.jsonl")" = 1 ] || fail '④ 실패 실행 기록 없음'

# ⑤ 거부: team-lead가 아닌 파인, 워커 안의 재호출, 없는 워커, 빈 요청, 잘못된 Task ID. 거부하면 codex를 부르지 않는다.
rm -f "$FAKE_OUT/args"
refuse() { if "$@" > /dev/null 2>&1; then fail "⑤ 통과함: $*"; fi; [ ! -e "$FAKE_OUT/args" ] || fail "⑤ 거부했는데 codex 실행: $*"; }
refuse env TMUX_PANE=%2 FAKE_ROLE=code-reviewer "$repo_dir/bin/codex-worker" hybrid-ui-designer --task UI1 --brief /dev/null
refuse env TEAM_WORKER=hybrid-ui-designer "$repo_dir/bin/codex-worker" hybrid-ui-designer --task UI1 --brief - <<< x
refuse "$repo_dir/bin/codex-worker" hybrid-frontend --task UI1 --brief - <<< x   # 프론트 구현은 Claude 자식이라 워커가 없다.
refuse "$repo_dir/bin/codex-worker" hybrid-ui-designer --task UI1 --brief - <<< '  '
refuse "$repo_dir/bin/codex-worker" hybrid-ui-designer --task '../x' --brief - <<< x
err="$("$repo_dir/bin/codex-worker" nope --task UI1 --brief - <<< x 2>&1 || true)"
grep -q '있는 워커: hybrid-ui-designer' <<< "$err" || fail "⑤ 워커 목록 안내 없음: $err"

# ⑥ 워커 환경에서는 snapshot 판정 기록을 거부한다. 읽기(id, status)는 된다.
for c in 'start --task UI1 --kind ui' 'record --task UI1 --stage tests --expect x index.html' 'hold --task UI1 --reason r' 'release --task UI1 --reason r'; do
    # shellcheck disable=SC2086
    if TEAM_WORKER=hybrid-ui-designer "$repo_dir/bin/snapshot" $c > /dev/null 2>&1; then fail "⑥ 워커가 snapshot $c 실행"; fi
done
TEAM_WORKER=hybrid-ui-designer "$repo_dir/bin/snapshot" id index.html > /dev/null || fail '⑥ 워커의 snapshot id가 막힘'
[ ! -d "$(git rev-parse --git-common-dir)/team-approvals" ] || fail '⑥ 워커가 승인 원장을 만듦'

# ⑦ 워커 정의: UI 설계 워커만 있고 Astra, 샌드박스 쓰기 범위다. 은퇴한 Claude UI 설계 자식 정의는 없다.
[ "$(cd "$repo_dir/team/hybrid/workers" && ls)" = hybrid-ui-designer.toml ] || fail '⑦ 워커 목록이 다름'
[ ! -e "$repo_dir/team/hybrid/agents/claude/hybrid-ui-designer.md" ] || fail '⑦ Claude UI 설계 자식이 남음'
# ⑧ 지침: 리드는 UI 명세를 Codex 워커로, 구현을 Sonnet 고정 자식으로 맡기고 대신하지 않는다. 리뷰어는 Design QA로 실제 화면을 본다.
lead="$repo_dir/team/hybrid/team-lead.md" reviewer="$repo_dir/team/hybrid/code-reviewer.md"
grep -q 'codex-worker hybrid-ui-designer --task <id> --brief <요청 파일>' "$lead" || fail '⑧ 리드 지침에 워커 실행법 없음'
grep -q 'UI 명세를 나나 Claude 자식이 쓰지 않는다. 프론트엔드 구현과 반려 수정을 나나 다른 자식' "$lead" || fail '⑧ 리드 지침에 대체 금지 없음'
grep -q 'Agent 호출에 `model` 인자를 주지 않는다' "$lead" && grep -q 'Spec: <UI 명세 경로 또는 none>' "$lead" || fail '⑧ 리드 지침의 모델 고정, Spec 전달 없음'
grep -q '`hybrid-design-qa`(GPT-6.3 Astra)' "$reviewer" && grep -q '`codex-worker`를 부르지 않는다' "$reviewer" || fail '⑧ 리뷰어 지침의 Design QA, 워커 분리 없음'
! grep -q '`design-qa`' "$reviewer" || fail '⑧ 리뷰어가 6인 구성 design-qa를 부름'
echo 'PASS: codex_worker_test'
