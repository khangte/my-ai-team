#!/bin/bash
# 하이브리드 판정 계약: 작업 유형별 필수 단계, 파인 역할 기반 판정 권한, 재전송 중복 방지,
# 늦은 판정 격리, 수정 왕복 한도 보류, 단계 순서, 반려 뒤 늦은 통과, 파인 세대, 동시 갱신이 모두 커밋 전 verify를 막는다.
set -euo pipefail
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
expect_fail() { if "$@" > "$t/out" 2>&1; then fail "통과하면 안 됨: $* $(cat "$t/out")"; fi; }

# tmux 대역: display-message는 현재 파인의 @role, 세션 @team_mode, pane_pid(기본은 이 셸, 조상 프로세스)를 돌려준다.
mkdir "$t/bin"
cat > "$t/bin/tmux" <<'SH'
#!/bin/bash
[ "$1" = display-message ] && { printf '%s|%s|%s\n' "${FAKE_ROLE:-}" "${FAKE_MODE:-}" "${FAKE_PID:-}"; exit 0; }
exit 1
SH
chmod +x "$t/bin/tmux"
export PATH="$t/bin:$PATH" TMUX_PANE=%9 FAKE_MODE=hybrid FAKE_PID=$$
as() { local role="$1"; shift; FAKE_ROLE="$role" "$repo_dir/bin/snapshot" "$@"; }
rec() { # <파인 역할> <task> <stage> [옵션...] : 지금 내용으로 검사 결과와 증거를 붙여 기록한다
    local role="$1" task="$2" stage="$3"; shift 3
    as "$role" record --task "$task" --stage "$stage" --expect "$(as "$role" id a.txt)" --check 'git diff --check=0' --evidence ev.md "$@" a.txt
}
bare() { # 검사 결과와 증거 없이 기록한다
    local role="$1" task="$2" stage="$3"; shift 3
    as "$role" record --task "$task" --stage "$stage" --expect "$(as "$role" id a.txt)" "$@" a.txt
}

mkdir "$t/r"; cd "$t/r"
git init -q -b main . && git config user.email t@t && git config user.name t
# 화면 증거 파일은 실제로 있어야 한다. 변경 경로에 섞이지 않게 git에서 뺀다.
printf 'ev.md\nshot.png\nnotes.md\n' >> .git/info/exclude; : > ev.md; : > shot.png; : > notes.md
printf 'a\n' > a.txt; git add . && git commit -qm init
printf 'a2\n' > a.txt

# ① 작업 유형을 고정하지 않은 하이브리드 작업은 기록도 verify도 실패한다.
expect_fail rec code-reviewer T1 review
git add a.txt
expect_fail as team-lead verify --task T1 --staged --stage review
grep -q '작업 유형 기록 없음' "$t/out" || fail "① 사유: $(cat "$t/out")"

# ② planned 작업에 --stage review만 지정하면 criteria 누락으로 실패한다(기획서 회귀 사례).
as team-lead start --task T1 --kind planned > /dev/null
rec team-lead T1 criteria > /dev/null
rec code-reviewer T1 review > /dev/null
expect_fail as team-lead verify --task T1 --staged --stage review
grep -q '필수 단계 지정 누락 criteria' "$t/out" || fail "② 누락 미검출: $(cat "$t/out")"
# 나중의 start로 유형을 낮춰도 필수 단계는 줄지 않는다.
as team-lead start --task T1 --kind small | grep -q 'criteria, review' || fail '② 필수 단계가 줄어듦'

# ③ 판정 권한은 --role 문자열이 아니라 실행 파인의 @role로 정한다.
expect_fail rec team-lead T1 review --role code-reviewer
grep -q 'code-reviewer 파인만' "$t/out" || fail "③ team-lead의 review 기록이 허용됨: $(cat "$t/out")"
expect_fail rec code-reviewer T1 criteria --role architect
rec team-lead T1 criteria --role architect > /dev/null || fail '③ 설계 자식의 대조 기록이 거부됨'
as team-lead verify --task T1 --staged --stage criteria --stage review > /dev/null || fail "③ 유효한 판정이 실패: $(as team-lead verify --task T1 --staged --stage criteria --stage review)"
as team-lead status --task T1 | grep -q '^review, -, code-reviewer, pass' || fail "③ status에 판정자 없음: $(as team-lead status --task T1)"

# ④ 같은 판정의 재전송은 한 번만 반영한다.
ledger="$(git rev-parse --git-common-dir)/team-approvals/T1.jsonl"
before="$(wc -l < "$ledger")"
rec code-reviewer T1 review > /dev/null 2> "$t/err"
[ "$(wc -l < "$ledger")" = "$before" ] && grep -q '같은 판정이 이미 있다' "$t/err" || fail '④ 중복 판정이 다시 기록됨'

# ⑤ 이전 변경본의 늦은 승인은 기록만 남고 유효한 판정을 덮지 않는다.
old="$(as code-reviewer id a.txt)"
printf 'a3\n' > a.txt; git add a.txt
rec team-lead T1 criteria > /dev/null
rec code-reviewer T1 review > /dev/null
expect_fail as code-reviewer record --task T1 --stage review --expect "$old" a.txt
as team-lead verify --task T1 --staged --stage criteria --stage review > /dev/null || fail '⑤ 늦은 승인이 유효한 판정을 덮음'
grep -q '"superseded": true' "$ledger" || fail '⑤ 늦은 판정이 기록되지 않음'
as team-lead status --task T1 | grep -q '늦은 판정 1건' || fail '⑤ status에 늦은 판정 표시 없음'

# ⑥ 승인 뒤 바뀐 내용과 실패 판정은 커밋을 막는다.
printf 'a4\n' > a.txt; git add a.txt
expect_fail as team-lead verify --task T1 --staged --stage criteria --stage review
rec team-lead T1 criteria > /dev/null
rec code-reviewer T1 review --status fail > /dev/null
expect_fail as team-lead verify --task T1 --staged --stage criteria --stage review

# ⑦ 수정 왕복 두 번 뒤 세 번째 반려에서 보류하고, 보류 중에는 통과 판정이 있어도 verify가 실패한다.
as team-lead start --task T2 --kind small > /dev/null
for n in 1 2; do printf "r$n\n" > a.txt; rec code-reviewer T2 review --status fail > /dev/null; done
as team-lead status --task T2 | grep -q '^보류' && fail '⑦ 두 번째 반려에서 이미 보류됨'
printf 'r3\n' > a.txt; rec code-reviewer T2 review --status fail --evidence notes.md > /dev/null 2> "$t/err"
grep -q '보류' "$t/err" || fail '⑦ 세 번째 반려에서 보류하지 않음'
printf 'r4\n' > a.txt; rec code-reviewer T2 review > /dev/null; git add a.txt
expect_fail as team-lead verify --task T2 --staged --stage review
grep -q '보류 중' "$t/out" || fail "⑦ 보류 사유 없음: $(cat "$t/out")"
as team-lead release --task T2 --reason 'user decided' > /dev/null
as team-lead verify --task T2 --staged --stage review > /dev/null || fail '⑦ 사용자 결정 뒤 release가 풀리지 않음'

# ⑧ hold는 재개 지점을 남기고 release 전까지 verify를 막는다.
as team-lead hold --task T2 --stage review --reason 'reviewer pane stopped' --resume 'resend review request' > /dev/null
as team-lead status --task T2 | grep -q '재개 resend review request' || fail '⑧ 재개 지점 없음'
expect_fail as team-lead verify --task T2 --staged --stage review

# ⑨ 6인 구성(@team_mode 없음)은 기존처럼 권한과 유형 기록 없이 동작한다.
export FAKE_MODE=
rec architect T3 review > /dev/null || fail '⑨ 6인 구성의 기록이 거부됨'
as team-lead verify --task T3 --staged --stage review > /dev/null || fail '⑨ 6인 구성 verify 실패'

# ⑩ 필수 단계는 criteria, ui-review, review 순서로 통과한다. 앞 단계 전의 review 통과는 받지 않는다.
export FAKE_MODE=hybrid
printf 'u1\n' > a.txt; git add a.txt
as team-lead start --task T4 --kind ui-planned > /dev/null
expect_fail rec code-reviewer T4 review
grep -q 'criteria, ui-review 통과(같은 변경본) 뒤에만' "$t/out" || fail "⑩ 순서 위반 review가 기록됨: $(cat "$t/out")"
rec team-lead T4 criteria > /dev/null
rec code-reviewer T4 ui-review > /dev/null
rec code-reviewer T4 review > /dev/null
as team-lead verify --task T4 --staged --stage criteria --stage ui-review --stage review > /dev/null || fail '⑩ 순서대로 통과한 작업이 실패'
# 작은 작업으로 시작해 review를 받은 뒤 계획 작업으로 늘리면, criteria 뒤에 review를 다시 받아야 한다.
as team-lead start --task T5 --kind small > /dev/null
rec code-reviewer T5 review > /dev/null
as team-lead start --task T5 --kind planned > /dev/null
rec team-lead T5 criteria > /dev/null
expect_fail as team-lead verify --task T5 --staged --stage criteria --stage review
grep -q 'criteria 통과보다 먼저 기록됨' "$t/out" || fail "⑩ 앞선 review가 통과됨: $(cat "$t/out")"
rec code-reviewer T5 review > /dev/null 2> "$t/err"
grep -q '같은 판정이 이미 있다' "$t/err" && fail '⑩ 순서를 맞추는 재기록이 중복으로 버려짐'
as team-lead verify --task T5 --staged --stage criteria --stage review > /dev/null || fail '⑩ 재기록 뒤 verify 실패'

# ⑪ 같은 변경본의 반려 뒤에 늦게 온 통과(이전 통과의 재전송)는 받지 않는다. 사용자 결정(release) 뒤에는 받는다.
as team-lead start --task T6 --kind small > /dev/null
rec code-reviewer T6 review > /dev/null
rec code-reviewer T6 review --status fail > /dev/null
expect_fail rec code-reviewer T6 review
grep -q '이미 반려됐다' "$t/out" || fail "⑪ 반려 뒤 통과가 기록됨: $(cat "$t/out")"
expect_fail as team-lead verify --task T6 --staged --stage review
as code-reviewer hold --task T6 --stage review --reason 'disputed finding' > /dev/null
sleep 1
as team-lead release --task T6 --reason 'user accepted' > /dev/null
rec code-reviewer T6 review > /dev/null || fail '⑪ 사용자 결정 뒤 통과가 거부됨'

# ⑫ start 전의 hold는 작업 유형 기록이 아니다. 기록과 verify는 여전히 start를 요구한다.
as team-lead hold --task T7 --stage review --reason 'reviewer unavailable' > /dev/null
as team-lead release --task T7 --reason 'restarted' > /dev/null
expect_fail rec code-reviewer T7 review
grep -q 'snapshot start로' "$t/out" || fail "⑫ start 없이 기록됨: $(cat "$t/out")"
expect_fail as team-lead verify --task T7 --staged --stage review
grep -q '작업 유형 기록 없음' "$t/out" || fail "⑫ start 없이 통과: $(cat "$t/out")"

# ⑬ 일반 팀(six)에서 시작한 작업을 하이브리드 파인이 이어받으면 하이브리드 규칙을 적용한다.
FAKE_MODE= as team-lead start --task T8 --kind small > /dev/null
expect_fail rec team-lead T8 review
grep -q 'code-reviewer 파인만' "$t/out" || fail "⑬ six 시작 작업에서 lead의 review가 허용됨: $(cat "$t/out")"
expect_fail as code-reviewer start --task T8 --kind planned
grep -q 'team-lead 파인만' "$t/out" || fail "⑬ reviewer의 start가 허용됨: $(cat "$t/out")"
expect_fail as code-reviewer release --task T8 --reason x
FAKE_MODE=weird expect_fail as team-lead status --task T8
grep -q '알 수 없는 @team_mode' "$t/out" || fail "⑬ 잘못된 방식 값이 통과: $(cat "$t/out")"

# ⑭ 판정자는 TMUX_PANE의 pane_pid가 조상일 때만 인정한다. 다른 파인 가장과 재기동 전 세대의 늦은 기록을 막는다.
sleep 30 & other=$!
FAKE_PID=$other expect_fail rec code-reviewer T8 review
grep -q '실행 파인: -' "$t/out" || fail "⑭ 조상이 아닌 파인으로 기록됨: $(cat "$t/out")"
kill "$other" 2> /dev/null || true; wait "$other" 2> /dev/null || true
rec code-reviewer T8 review > /dev/null || fail '⑭ 현재 세대 기록이 거부됨'
grep -q "\"generation\": $$" "$(git rev-parse --git-common-dir)/team-approvals/T8.jsonl" || fail '⑭ 판정에 파인 세대 없음'

# ⑮ 동시 start의 필수 단계 합집합과 동시 재전송의 중복 제거는 잠금으로 유실되지 않는다.
# 읽기와 쓰기 사이를 늘려 잠금이 없으면 반드시 겹치게 한다.
python3 -I -B - "$repo_dir/lib/team-snapshot.py" "$(as team-lead id a.txt)" <<'PY' || fail '⑮ 동시 갱신 유실'
import importlib.util, json, multiprocessing, sys, time
spec = importlib.util.spec_from_file_location("snap", sys.argv[1]); snap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(snap)
rev = sys.argv[2]
def slow(name):
    original = getattr(snap, name)
    def wrapped(*a):
        time.sleep(0.4)
        return original(*a)
    setattr(snap, name, wrapped)
def run(role, argv):
    snap.pane_context = lambda: (role, "hybrid", None)
    slow("write_meta"); slow("append_record")
    sys.exit(snap.main(argv))
def together(calls):
    jobs = [multiprocessing.Process(target=run, args=c) for c in calls]
    [j.start() for j in jobs]; [j.join(30) for j in jobs]
    assert [j.exitcode for j in jobs] == [0] * len(jobs), [j.exitcode for j in jobs]
together([("team-lead", ["start", "--task", "C1", "--kind", k]) for k in ("planned", "ui", "doc")])
meta = snap.read_meta("C1")
assert sorted(meta["required"]) == ["criteria", "doc-review", "review", "ui-review"], meta
assert len(meta["log"]) == 3, meta["log"]
snap.pane_context = lambda: ("team-lead", "hybrid", None)
assert snap.main(["start", "--task", "C2", "--kind", "small"]) == 0
together([("code-reviewer", ["record", "--task", "C2", "--stage", "review", "--expect", rev, "--check", "t=0", "a.txt"])] * 4)
rows = snap.read_records("C2")
assert len(rows) == 1, rows
PY

# ⑯ 하이브리드 코드 승인은 검사 결과가, 화면 검수 통과는 증거 경로가 있어야 한다. 반려는 검사 없이도 받는다.
printf 'e1\n' > a.txt; git add a.txt
as team-lead start --task T9 --kind ui > /dev/null
expect_fail bare code-reviewer T9 ui-review
grep -q '화면 증거 경로' "$t/out" || fail "⑯ 증거 없는 ui-review 통과가 기록됨: $(cat "$t/out")"
bare code-reviewer T9 ui-review --evidence shot.png > /dev/null || fail '⑯ 증거 있는 ui-review가 거부됨'
expect_fail bare code-reviewer T9 review
grep -q '검사 결과(--check' "$t/out" || fail "⑯ 검사 없는 review 통과가 기록됨: $(cat "$t/out")"
bare code-reviewer T9 review --status fail > /dev/null || fail '⑯ 검사 없는 반려가 거부됨'
FAKE_MODE= bare architect T10 review > /dev/null || fail '⑯ 6인 구성의 검사 없는 기록이 거부됨'

# ⑰ verify는 진행 중인 기록이 끝난 뒤의 원장을 읽는다. 기록 중(잠금 보유)에 시작한 verify가 끝난 기록의 반려를 놓치지 않는다.
printf 'v1\n' > a.txt; git add a.txt
as team-lead start --task T11 --kind small > /dev/null
rec code-reviewer T11 review > /dev/null
python3 -I -B - "$repo_dir/lib/team-snapshot.py" "$(as team-lead id a.txt)" "$$" <<'PY' &
import importlib.util, sys, time
spec = importlib.util.spec_from_file_location("snap", sys.argv[1]); snap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(snap)
snap.pane_context = lambda: ("code-reviewer", "hybrid", int(sys.argv[3]))
original = snap.append_record
def slow(*a):
    time.sleep(1.5)
    return original(*a)
snap.append_record = slow
sys.exit(snap.main(["record", "--task", "T11", "--stage", "review", "--status", "fail", "--expect", sys.argv[2], "a.txt"]))
PY
writer=$!
sleep 0.5
expect_fail as team-lead verify --task T11 --staged --stage review
grep -q '판정이 pass가 아님' "$t/out" || fail "⑰ 기록 중 verify가 이전 통과를 유효로 봄: $(cat "$t/out")"
wait "$writer" || fail '⑰ 동시 반려 기록 실패'

# ⑱ 별도 PID 네임스페이스(샌드박스)에서 기록하면 판정자를 확인할 수 없다고 알린다.
if unshare --user --map-root-user --pid --fork --mount-proc true 2> /dev/null; then
    printf 'n1\n' > a.txt; git add a.txt
    as team-lead start --task T12 --kind small > /dev/null
    rev="$(as team-lead id a.txt)"
    if FAKE_ROLE=code-reviewer unshare --user --map-root-user --pid --fork --mount-proc \
        "$repo_dir/bin/snapshot" record --task T12 --stage review --expect "$rev" --check 'x=0' a.txt > "$t/out" 2>&1; then
        fail "⑱ 샌드박스 기록이 통과: $(cat "$t/out")"
    fi
    grep -q '별도 PID 네임스페이스' "$t/out" || fail "⑱ 샌드박스 안내 없음: $(cat "$t/out")"
else
    echo 'SKIP ⑱: unshare 불가'
fi

# ⑲ 같은 변경본의 tests 기록(구현 자식 테스트 결과)을 review에 붙여 다시 돌리지 않는다. 다른 변경본의 결과는 붙지 않는다.
printf 'r1\n' > a.txt; git add a.txt
as team-lead start --task T13 --kind small > /dev/null
bare team-lead T13 tests --check 'python3 -m pytest -q=0' > /dev/null
as code-reviewer checks --task T13 a.txt | grep -q 'tests, team-lead, exit 0: python3 -m pytest -q' || fail "⑲ checks 출력: $(as code-reviewer checks --task T13 a.txt)"
bare code-reviewer T13 review --reuse-checks > /dev/null || fail '⑲ 재사용 검사로 review 통과 실패'
grep -q '"reused": "team-lead"' "$(git rev-parse --git-common-dir)/team-approvals/T13.jsonl" || fail '⑲ 재사용 표시 없음'
printf 'r2\n' > a.txt; git add a.txt
expect_fail bare code-reviewer T13 review --reuse-checks
grep -q '검사 결과(--check' "$t/out" || fail "⑲ 다른 변경본 결과가 붙음: $(cat "$t/out")"

# ⑳ 같은 명령의 tests 결과가 나중에 실패로 바뀌면 앞선 성공을 재사용해 통과시키지 않는다.
printf 's1\n' > a.txt; git add a.txt
as team-lead start --task T14 --kind small > /dev/null
bare team-lead T14 tests --check 'bash t.sh=0' > /dev/null
bare team-lead T14 tests --check 'bash t.sh=1' --status fail > /dev/null
expect_fail bare code-reviewer T14 review --reuse-checks
grep -q '실패한 검사' "$t/out" || fail "⑳ 나중 실패를 덮고 이전 성공을 재사용: $(cat "$t/out")"

# ㉑ 같은 초 안에서 release 뒤 반려가 오면 그 변경본의 통과는 막힌다. release 전 반려는 풀린다.
printf 's2\n' > a.txt; git add a.txt
python3 -I -B - "$repo_dir/lib/team-snapshot.py" "$$" <<'PY' || fail '㉑ 같은 초 release 순서'
import contextlib, importlib.util, io, sys
spec = importlib.util.spec_from_file_location("snap", sys.argv[1]); snap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(snap)
snap.now = lambda: "2026-12-21T00:00:00+00:00"
def run(role, *argv):
    snap.pane_context = lambda: (role, "hybrid", int(sys.argv[2]))
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        try:
            return snap.main(list(argv))
        except SystemExit as e:
            return e.code
rev = snap.revision(snap.resolve_base("HEAD"), ["a.txt"])[0]
rec = lambda task, status: run("code-reviewer", "record", "--task", task, "--stage", "review", "--status", status,
                               "--expect", rev, "--check", "t=0" if status == "pass" else "t=1", "a.txt")
assert run("team-lead", "start", "--task", "T15", "--kind", "small") == 0
assert run("team-lead", "hold", "--task", "T15", "--reason", "x") == 0
assert run("team-lead", "release", "--task", "T15", "--reason", "y") == 0
assert rec("T15", "fail") == 0
assert rec("T15", "pass") == 1, "release 뒤 같은 초 반려를 통과가 덮음"
assert run("team-lead", "start", "--task", "T16", "--kind", "small") == 0
assert rec("T16", "fail") == 0
assert run("code-reviewer", "hold", "--task", "T16", "--reason", "x") == 0
assert run("team-lead", "release", "--task", "T16", "--reason", "user") == 0
assert rec("T16", "pass") == 0, "release 전 반려가 사용자 결정 뒤에도 통과를 막음"
PY

# ㉒ checks는 공유 잠금으로 읽는다. 기록(배타 잠금)이 끝날 때까지 기다린다.
lock="$(git rev-parse --path-format=absolute --git-common-dir)/team-approvals/T14.lock"
flock "$lock" sleep 2 & locker=$!
sleep 0.3
if timeout 1 "$repo_dir/bin/snapshot" checks --task T14 a.txt > /dev/null 2>&1; then fail '㉒ 배타 잠금 중 checks가 바로 반환'; fi
wait "$locker"
as code-reviewer checks --task T14 a.txt > /dev/null || fail '㉒ 잠금 해제 뒤 checks 실패'

# ㉓ 화면 증거는 실제 로컬 파일이나 http(s) URL이어야 한다.
printf 'u1\n' > a.txt; git add a.txt
as team-lead start --task T17 --kind ui > /dev/null
expect_fail bare code-reviewer T17 ui-review --evidence missing.png
grep -q '화면 증거를 찾을 수 없다.*missing.png' "$t/out" || fail "㉓ 없는 증거로 ui-review 통과: $(cat "$t/out")"
expect_fail bare code-reviewer T17 ui-review --evidence shot.png --evidence gone.md
bare code-reviewer T17 ui-review --evidence "$PWD/shot.png#top" > /dev/null || fail '㉓ 절대 경로와 조각 증거 거부'
printf 'u2\n' > a.txt; git add a.txt
bare code-reviewer T17 ui-review --evidence https://example.test/report > /dev/null || fail '㉓ URL 증거 거부'

# 디렉터리, 조각만, 호스트 없는 URL은 증거가 아니다.
mkdir -p evdir; echo evdir >> .git/info/exclude
for bad in . evdir '#top' 'https://' 'http:///x' 'https://[bad'; do
    expect_fail bare code-reviewer T17 ui-review --evidence "$bad"
    grep -q '화면 증거를 찾을 수 없다' "$t/out" || fail "㉓ 잘못된 증거 '$bad' 통과: $(cat "$t/out")"
done
printf 'u3\n' > a.txt; git add a.txt
bare code-reviewer T17 ui-review --evidence 'shot.png#top' > /dev/null || fail '㉓ 상대 경로 조각 증거 거부'

# ㉔ 예산은 1 이상이다.
expect_fail as team-lead start --task T18 --kind small --budget -5
expect_fail as team-lead start --task T18 --kind small --budget 0
grep -q '1 이상' "$t/out" || fail "㉔ 0 예산 허용: $(cat "$t/out")"
[ ! -e "$(git rev-parse --git-common-dir)/team-approvals/T18.task.json" ] || fail '㉔ 거부된 예산으로 작업이 생김'

# ㉕ 세 번째 반려 규칙은 지침과 snapshot이 같다: 리뷰어는 세 번째 변경본도 fail로 기록하고(자동 보류) blocked로 회신한다.
grep -q '^REWORK_LIMIT = 2$' "$repo_dir/lib/team-snapshot.py" || fail '㉕ 수정 왕복 한도가 2가 아님'
for f in team-lead code-reviewer; do grep -q '수정 왕복은 작업 전체에서 두 번까지다' "$repo_dir/team/hybrid/$f.md" || fail "㉕ $f 지침의 왕복 한도 문구 없음"; done
grep -q '세 번째 변경본을 반려할 때도 `--status fail' "$repo_dir/team/hybrid/code-reviewer.md" && grep -q 'Result: blocked' "$repo_dir/team/hybrid/code-reviewer.md" \
    || fail '㉕ 리뷰어 지침이 세 번째 반려를 기록하지 않음'
! grep -q '더 반려하지 않는다' "$repo_dir/team/hybrid/code-reviewer.md" || fail '㉕ 기록 없이 멈추는 옛 규칙이 남음'

# ㉖ 직접 구현 경로: 지침의 묶음 예시를 그대로 실행한다. 테스트가 실패하면 tests를 기록하지 않고 멈추고,
# 통과하면 같은 식별자의 tests 기록을 리뷰어가 붙여 독립 review를 기록해야 verify가 통과한다.
example="$(grep -o 'rev=\$(snapshot id <파일>) && [^`]*' "$repo_dir/team/hybrid/team-lead.md")"
[ -n "$example" ] || fail '㉖ 지침에 묶음 예시 없음'
example="${example//<파일>/a.txt}"; example="${example//<테스트 명령>/bash t.sh}"; example="${example//<id>/T19}"
snapshot() { as team-lead "$@"; }
echo t.sh >> .git/info/exclude
printf 'd1\n' > a.txt; git add a.txt
as team-lead start --task T19 --kind small > /dev/null
printf 'exit 1\n' > t.sh
if eval "$example" > /dev/null 2>&1; then fail '㉖ 실패한 테스트에서 묶음이 계속됨'; fi
! grep -q '"stage": "tests"' "$(git rev-parse --git-common-dir)/team-approvals/T19.jsonl" 2>/dev/null || fail '㉖ 실패한 테스트가 tests로 기록됨'
printf 'exit 0\n' > t.sh
eval "$example" > /dev/null || fail '㉖ 묶음 예시 실행 실패'
expect_fail as team-lead verify --task T19 --staged --stage review
bare team-lead T19 review --reuse-checks > /dev/null 2>&1 && fail '㉖ team-lead가 직접 구현을 스스로 승인함'
bare code-reviewer T19 review --reuse-checks > /dev/null || fail '㉖ 리뷰어가 tests 기록을 붙여 review 실패'
as team-lead verify --task T19 --staged --stage review > /dev/null || fail '㉖ 직접 구현 경로 verify 실패'
unset -f snapshot
lead="$repo_dir/team/hybrid/team-lead.md" reviewer="$repo_dir/team/hybrid/code-reviewer.md"
grep -q '`Owner: team-lead`' "$lead" && grep -q '직접 구현한 코드 수정은 작아도 리뷰를 받는다' "$lead" || fail '㉖ 리드 지침의 직접 구현 규칙 없음'
grep -q '위임 방식.*기본값(직접 구현, 직접 읽기, 오탈자 수정)보다 그 지시를 따른다.*`git commit`, 파인 간 전송, `snapshot` 판정 기록은 나만 한다' "$lead" \
    && grep -q '^- 위임 지시가 없으면 직접 한다:' "$lead" && grep -q '쓰는 경로가 겹치지 않는 자식만 병렬로' "$lead" || fail '㉖ 위임 우선, 병렬 규칙 없음'
grep -q '직접 구현이면 `Owner: F1=team-lead`' "$repo_dir/docs/guides/hybrid-team.md" || fail '㉖ 가이드의 Owner에 team-lead 없음'
grep -q '`Owner`가 team-lead면' "$reviewer" && grep -q 'F1=team-lead' "$reviewer" || fail '㉖ 리뷰어 지침이 직접 구현 경로와 어긋남'

echo 'PASS: hybrid_snapshot_test'
