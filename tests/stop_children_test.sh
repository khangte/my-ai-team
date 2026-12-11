#!/bin/bash
# bin/stop-children: 최근 셸 자식은 신호 생략, 오래된 자식은 무시하고 로그를 남긴다.
set -euo pipefail
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
t="$(mktemp -d)"; trap 'kill $parent 2>/dev/null || true; rm -rf "$t"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# parent 아래에 bash 자식 하나를 둔다.
bash -c 'bash -c "sleep 30; :" & wait' & parent=$!
sleep 1
sc="$repo_dir/bin/stop-children"

"$sc" "$parent" 0 600 r "$t" || fail '최근 자식인데 신호를 생략하지 않음'
grep -q StopSuppressed "$t/.team-logs/r.jsonl" || fail '생략 로그 없음'
if "$sc" "$parent" 0 0 r "$t"; then fail '오래된 자식을 작업 중으로 셈'; fi
grep -q StopStaleChildIgnored "$t/.team-logs/r.jsonl" || fail '무시 로그 없음'
child="$(pgrep -P "$parent" -x bash)"
if "$sc" "$parent" "$child" 600 r "$t"; then fail '제외 pid를 자식으로 셈'; fi
# 로그 정책: 0600, 자체 .gitignore, 역할명에 따옴표가 있어도 유효한 JSONL.
[ "$(stat -c %a "$t/.team-logs/r.jsonl")" = 600 ] || fail '로그 권한이 600이 아님'
[ -f "$t/.team-logs/.gitignore" ] || fail '.gitignore 없음'
"$sc" "$parent" 0 600 'q"x' "$t" || true
python3 -c 'import json,sys;[json.loads(l) for l in open(sys.argv[1])]' "$t/.team-logs/q\"x.jsonl" || fail 'JSONL이 깨짐'
echo 'PASS: stop_children_test'
