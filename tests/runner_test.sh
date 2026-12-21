#!/bin/bash
# bin/runner: 고정한 변경본을 임시 worktree에서 실행하고, 종료 이벤트를 한 번씩 남기며, 작업 예산을 넘으면 held로 멈춘다.
set -euo pipefail
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
run() { "$repo_dir/bin/runner" "$@"; }
cd "$t" && mkdir r && cd r
git init -q -b main . && git config user.email t@t && git config user.name t
printf 'echo base\n' > check.sh; printf 'x\n' > a.txt; git add . && git commit -qm init
printf 'grep -q fixed a.txt\n' > check.sh; printf 'fixed\n' > a.txt; printf 'scratch\n' > untracked-note
ev() { python3 -I -c 'import json,sys; print(" ".join("%s:%s:%s" % (e["event"], e.get("status", "-"), e["attempt"]) for e in map(json.loads, open(sys.argv[1]))))' "$(git rev-parse --git-common-dir)/team-runs/$1.jsonl"; }
before="$(git status --porcelain; git stash list; git worktree list | wc -l)"

# ① 고정한 변경본으로 통과. 작업 디렉터리, 인덱스, worktree 목록은 그대로다.
run run --task T1 --stage test --path check.sh --path a.txt -- bash check.sh > "$t/out" || fail "① 통과해야 함: $(cat "$t/out")"
grep -q '^passed T1 test attempt 1 sha256:' "$t/out" || fail "① 출력: $(cat "$t/out")"
[ "$before" = "$(git status --porcelain; git stash list; git worktree list | wc -l)" ] || fail '① 실제 작업 디렉터리나 worktree 목록이 바뀜'
[ "$(cat a.txt)" = fixed ] || fail '① 실제 파일이 바뀜'

# ② 실패하면 마지막 줄만 보여 주고 회차가 오른다. 같은 변경본의 다음 실행은 attempt 2다.
rc=0; run run --task T1 --stage lint --path a.txt -- bash -c 'seq 1 100000; exit 4' > "$t/out" || rc=$?
[ "$rc" = 1 ] && grep -q '^failed T1 lint attempt 1 .* exit=4' "$t/out" || fail "② 실패 처리: rc=$rc"
[ "$(wc -l < "$t/out")" -le 41 ] && tail -n1 "$t/out" | grep -qx 100000 || fail '② 실패 출력이 마지막 40줄로 제한되지 않음'
run run --task T1 --stage lint --path a.txt -- true > /dev/null
[ "$(ev T1)" = 'attempt.started:-:1 attempt.finished:passed:1 attempt.started:-:1 attempt.finished:failed:1 attempt.started:-:2 attempt.finished:passed:2' ] || fail "② 이벤트: $(ev T1)"

# ③ 없는 명령도 시작한 attempt를 failed로 닫는다.
rc=0; run run --task T2 --stage test --path a.txt -- /nonexistent/cmd > /dev/null || rc=$?
[ "$rc" = 1 ] && [ "$(ev T2)" = 'attempt.started:-:1 attempt.finished:failed:1' ] || fail "③ 없는 명령: rc=$rc $(ev T2)"

# ④ 작업 예산을 넘으면 실행하지 않고 held(task_budget_exhausted)를 남긴다. 변경본이 바뀌어도 같은 예산이다.
printf 'fixed again\n' > a.txt
rc=0; run run --task T1 --stage test --budget 3 --path a.txt -- touch "$t/ran" > "$t/out" || rc=$?
[ "$rc" = 3 ] && [ ! -e "$t/ran" ] && grep -q '^held T1 test' "$t/out" || fail "④ 예산 초과가 실행됨: rc=$rc"
grep -q '"reason": "task_budget_exhausted"' "$(git rev-parse --git-common-dir)/team-runs/T1.jsonl" || fail '④ held 이유 없음'
run status --task T1 | grep -q 'test: held' || fail '④ status에 held 없음'

# ⑤ 안전하지 않은 Task, 단계, 경로는 거부한다(상위 경로, 점 시작, 심볼릭 링크 디렉터리).
mkdir -p "$t/outside"; printf 'secret\n' > "$t/outside/f"; ln -s "$t/outside" linkdir
for args in "--task ../x --stage test" "--task .hidden --stage test" "--task T3 --stage ../x" "--task T3 --stage test --path ../outside/f" "--task T3 --stage test --path linkdir/f" "--task T3 --stage test --path .git/config"; do
    # shellcheck disable=SC2086
    if run run $args -- true > /dev/null 2>&1; then fail "⑤ 거부해야 함: $args"; fi
done
test ! -e "$(git rev-parse --git-common-dir)/team-runs/T3.jsonl" || fail '⑤ 거부한 실행이 기록됨'
# ⑥ 임시 worktree를 만들지 못해도 시작한 attempt를 held로 닫는다.
mkdir -p "$t/shim"; printf '#!/bin/bash\n[ "$1 $2" = "worktree add" ] && exit 128\nexec %q "$@"\n' "$(command -v git)" > "$t/shim/git"; chmod +x "$t/shim/git"
rc=0; PATH="$t/shim:$PATH" run run --task T4 --stage test --path a.txt -- true > "$t/out" 2>&1 || rc=$?
[ "$rc" = 3 ] && [ "$(ev T4)" = 'attempt.started:-:1 attempt.finished:held:1' ] || fail "⑥ 준비 실패: rc=$rc $(ev T4) $(cat "$t/out")"
grep -q '"reason": "runner_error' "$(git rev-parse --git-common-dir)/team-runs/T4.jsonl" || fail '⑥ 이유 없음'
# ⑦ 예산은 저장돼 --budget 없는 다음 호출에도 적용되고, 보류는 attempt 0이라 실제 회차와 겹치지 않는다.
rc=0; run run --task T1 --stage test --path a.txt -- touch "$t/ran2" > /dev/null || rc=$?
[ "$rc" = 3 ] && [ ! -e "$t/ran2" ] || fail "⑦ 저장된 예산이 적용되지 않음: rc=$rc"
python3 -I -c 'import json,sys; h=[e for e in map(json.loads, open(sys.argv[1])) if e.get("status")=="held"]; assert h and all(e["attempt"]==0 for e in h), h' \
    "$(git rev-parse --git-common-dir)/team-runs/T1.jsonl" || fail '⑦ held가 attempt 0이 아님'

# ⑧ 절대 경로나 트리 밖으로 나가는 링크(추적된 링크 포함)는 실행하지 않고 held로 남긴다. 실제 파일은 그대로다.
ln -s "$PWD/a.txt" abs-link
rc=0; run run --task T5 --stage test --path abs-link -- sh -c 'echo changed > abs-link' > /dev/null || rc=$?
[ "$rc" = 3 ] && [ "$(cat a.txt)" = 'fixed again' ] || fail "⑧ 절대 링크로 실제 파일이 바뀜: rc=$rc $(cat a.txt)"
rm abs-link; git stash -q -u; ln -s ../escape tracked-link; git add tracked-link; git commit -qm link; git stash pop -q
rc=0; run run --task T6 --stage test --path a.txt -- true > /dev/null || rc=$?
[ "$rc" = 3 ] && grep -q 'unsafe_symlink tracked-link' "$(git rev-parse --git-common-dir)/team-runs/T6.jsonl" || fail "⑧ 추적된 탈출 링크: rc=$rc"
git rm -q tracked-link; git commit -qm unlink; rm linkdir

# ⑨ 경로를 생략한 실행은 새 파일이 생기면 status에서 낡음으로 표시한다.
run run --task T7 --stage test -- true > /dev/null || fail "⑨ 실행 실패"
run status --task T7 | grep -q 'test: passed' && ! run status --task T7 | grep -q '현재 변경본과 다름' || fail '⑨ 직후가 낡음으로 표시됨'
printf 'n\n' > brand-new.txt
run status --task T7 | grep -q '현재 변경본과 다름' || fail '⑨ 새 파일이 낡음으로 드러나지 않음'
test ! -e "$repo_dir/lib/__pycache__" || fail '⑨ lib에 __pycache__가 생김'
echo 'PASS: runner_test'
