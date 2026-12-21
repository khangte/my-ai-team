#!/bin/bash
# bin/snapshot: 판정은 검증한 변경본에 묶이고, 승인 뒤 수정, 동시 변경, 범위 밖 스테이징, 모드 변경으로는 통과하지 못한다.
set -euo pipefail
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
snap() { "$repo_dir/bin/snapshot" "$@"; }
rec() { # <task> <stage> [옵션...] -- <경로...> : 지금 내용의 식별자를 받아 그대로 기록한다
    local task="$1" stage="$2"; shift 2
    local opts=() id
    while [ "$1" != -- ]; do opts+=("$1"); shift; done; shift
    id="$(snap id "$@")"
    snap record --task "$task" --stage "$stage" --expect "$id" "${opts[@]}" "$@"
}
expect_fail() { if "$@" > "$t/out" 2>&1; then fail "통과하면 안 됨: $* $(cat "$t/out")"; fi; }

new_repo() {
    rm -rf "$t/r"; mkdir "$t/r"; cd "$t/r"
    git init -q -b main . && git config user.email t@t && git config user.name t
    printf 'a\n' > a.txt; printf 'b\n' > b.txt; printf '.team/\n' > .gitignore; git add . && git commit -qm init
    printf 'a2\n' > a.txt; printf 'new\n' > c.txt
}

new_repo
# 식별자는 내용이 같으면 같고 경로 생략 시 새 파일까지 포함한다.
rev="$(snap id)"
[ "$rev" = "$(snap id a.txt c.txt)" ] || fail '경로 생략 시 변경 경로 집합이 다름'
[[ "$rev" =~ ^sha256:[0-9a-f]{64}$ ]] || fail "식별자 형식: $rev"

# ① 검증 시작 때 받은 식별자와 기록 시점 내용이 다르면 기록하지 않는다. --expect 없는 기록도 거부한다.
printf 'a3\n' > a.txt
expect_fail snap record --task T-1 --stage review --expect "$rev" a.txt c.txt
expect_fail snap record --task T-1 --stage criteria a.txt c.txt
printf 'a2\n' > a.txt

# ② 같은 변경본에 리뷰, 완료조건, UI 판정을 기록하면 verify가 통과한다. 검사 명령과 결과를 함께 남긴다.
[ "$(snap record --task T-1 --stage review --role code-reviewer --expect "$rev" --check 'bash t.sh=0' a.txt c.txt)" = "$rev" ] || fail '② 기록 식별자 불일치'
rec T-1 criteria --role architect -- a.txt c.txt > /dev/null
dup="$(rec T-1 ui-review --role uiux-designer --evidence qa.md --check 'bash t.sh=0' -- a.txt c.txt 2>&1 >/dev/null)"
[[ "$dup" == *'같은 명령 결과가 이미 있다'* ]] || fail "② 같은 변경본의 같은 명령 재실행을 표시하지 않음: $dup"
snap verify --task T-1 --stage review --stage criteria --stage ui-review > /dev/null || fail '② 유효한 판정이 실패함'
ledger="$(git rev-parse --git-common-dir)/team-approvals/T-1.jsonl"
python3 -I -c 'import json,sys; r=[x for x in map(json.loads, open(sys.argv[1])) if not x.get("superseded")][0]; assert r["checks"]==[{"command":"bash t.sh","exit":0}] and r["role"]=="code-reviewer", r' "$ledger" \
    || fail '② 검사 명령과 결과가 기록되지 않음'
[ -z "$(git status --porcelain --ignored | grep team-approvals || true)" ] || fail '② 판정 기록이 워킹트리에 남음'
# 요구 단계는 명시해야 하고, 기록 없는 단계는 실패한다.
expect_fail snap verify --task T-1
expect_fail snap verify --task T-1 --stage review --stage nope

# ③ 승인 뒤 수정하면 모든 판정이 보류되고 verify가 실패한다.
printf 'a4\n' > a.txt
expect_fail snap verify --task T-1 --stage review
grep -q '실패 review: 내용 변경 a.txt' "$t/out" || fail "③ 변경 경로 미표시: $(cat "$t/out")"
snap status --task T-1 | grep -q '^ui-review, .*보류(재검증 필요' || fail '③ status가 영향받은 판정을 보류로 표시하지 않음'
printf 'a2\n' > a.txt

# ④ 스테이징 대조: 승인 내용만 스테이징하면 통과, 범위 밖 경로, 다른 내용, 실행 비트 변경은 실패.
git add a.txt c.txt
snap verify --task T-1 --staged --stage review > /dev/null || fail '④ 승인한 스테이징이 실패함'
printf 'b2\n' > b.txt; git add b.txt
expect_fail snap verify --task T-1 --staged --stage review
grep -q '승인 범위 밖 변경 b.txt' "$t/out" || fail "④ 범위 밖 경로 미표시: $(cat "$t/out")"
git restore --staged b.txt
printf 'a5\n' > a.txt; git add a.txt; printf 'a2\n' > a.txt
expect_fail snap verify --task T-1 --staged --stage review
git add a.txt
git update-index --chmod=+x a.txt
expect_fail snap verify --task T-1 --staged --stage review
git update-index --chmod=-x a.txt
chmod +x a.txt
expect_fail snap verify --task T-1 --stage review
chmod -x a.txt

# ⑤ 단계별 판정의 변경본이 다르면 실패하고, fail 판정과 실패한 검사의 pass 기록은 통과시키지 않는다.
rec T-2 review -- a.txt > /dev/null
rec T-2 criteria -- a.txt c.txt > /dev/null
expect_fail snap verify --task T-2 --stage review --stage criteria
grep -q '변경본이 서로 다르다' "$t/out" || fail '⑤ 불일치 미표시'
rec T-3 review --status fail -- a.txt > /dev/null
expect_fail snap verify --task T-3 --stage review
expect_fail rec T-4 review --check 'false=1' -- a.txt
expect_fail snap verify --task T-9 --stage review

# ⑥ 커밋 사후 대조: 승인 내용 그대로면 통과, HEAD가 기준에서 움직였으면 스테이징 대조는 실패.
git commit -qm next
snap verify --task T-1 --commit HEAD --stage review --stage criteria --stage ui-review > /dev/null || fail '⑥ 승인 내용 커밋이 실패함'
expect_fail snap verify --task T-1 --staged --stage review
grep -q '기준 커밋에서 움직임' "$t/out" || fail "⑥ 기준 이동 미표시: $(cat "$t/out")"

# ⑦ 역할 작업 디렉터리에서 받은 식별자와 기록은 루트와 같고, 이후 인덱스 변경을 놓치지 않는다.
new_repo
mkdir -p .team/code-reviewer .team/team-lead
root_id="$(snap id a.txt)"
( cd .team/code-reviewer && [ "$(snap id a.txt)" = "$root_id" ] && [ "$(snap id "$PWD/../../a.txt")" = "$root_id" ] && rec T review -- a.txt > /dev/null ) || fail '⑦ 역할 디렉터리 식별자가 루트와 다름'
python3 -I -c 'import json,sys; r=json.loads(open(sys.argv[1]).readline()); assert r["files"]["a.txt"] and r["files"]["a.txt"].startswith("100644 "), r' \
    "$(git rev-parse --git-common-dir)/team-approvals/T.jsonl" || fail '⑦ 루트 기준 경로로 기록되지 않음'
printf 'unapproved\n' > a.txt; git add a.txt
( cd .team/team-lead && expect_fail snap verify --task T --staged --stage review )

# ⑧ 심볼릭 링크 대상과 한글 경로를 내용으로 대조한다.
new_repo
ln -s a.txt link; printf 'x\n' > '화면.txt'
rec T review -- link '화면.txt' > /dev/null
git add link '화면.txt'
snap verify --task T --staged --stage review > /dev/null || fail '⑧ 승인한 링크와 한글 경로가 실패함'
ln -sfn b.txt link; git add link
expect_fail snap verify --task T --staged --stage review
grep -q '내용 변경 link' "$t/out" || fail "⑧ 링크 대상 변경 미검출: $(cat "$t/out")"

# ⑨ CRLF 체크아웃(core.autocrlf)도 인덱스와 같은 내용으로 본다. 심볼릭 링크 디렉터리를 거치는 경로는 거부한다.
new_repo
git config core.autocrlf true
printf 'crlf line\r\n' > a.txt
rec T review -- a.txt > /dev/null; git add a.txt 2>/dev/null
snap verify --task T --staged --stage review > /dev/null || fail '⑨ CRLF 정규화를 내용 변경으로 봄'
mkdir -p "$t/outside"; printf 's\n' > "$t/outside/f"; ln -s "$t/outside" linkdir
expect_fail snap id linkdir/f
expect_fail snap id ../outside/f

# 역할 PATH(setup-team.sh의 $BIN_DIR)와 Docker 이미지(bin, lib COPY)에서 같은 진입점으로 실행된다.
test -x "$repo_dir/bin/snapshot" || fail 'bin/snapshot 실행 권한 없음'
grep -q '^TEAM_PATH="$BIN_DIR:' "$repo_dir/setup-team.sh" || fail '역할 PATH에 bin 없음'
grep -q '^COPY --chown=user:user bin /opt/ai-setup/bin$' "$repo_dir/Dockerfile" && grep -q '^COPY --chown=user:user lib /opt/ai-setup/lib$' "$repo_dir/Dockerfile" || fail 'Docker 이미지에 bin, lib 없음'
ln -s "$repo_dir/bin/snapshot" "$t/snapshot-link"; cd "$t/r"; [[ "$("$t/snapshot-link" id link)" =~ ^sha256: ]] || fail '심볼릭 링크로 연 진입점 실패'

echo 'PASS: snapshot_test'
