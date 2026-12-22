#!/bin/bash
# log-hook: stdout을 비우고, 시크릿, .env, 편집 본문을 로그에 남기지 않으며, 권한 600으로 쓰는지 검증한다.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
hook="$repo_dir/bin/log-hook"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
fail() { printf '실패: %s\n' "$*" >&2; exit 1; }

project="$test_dir/project"
log="$project/.team-logs/architect.jsonl"
out="$test_dir/out"

# 시크릿 원문은 조립해서 만든다. 테스트 파일 자체가 스캐너에 걸리지 않게 한다.
gh_token="ghp_$(printf 'a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5')"
bearer="abcdefghijklmnop123"
ant_key="sk-ant-api03-$(printf 'Qw3rTy7UiOp9AsDf1GhJk5LzXc8VbNm2')"
url_pass="hunter2pass"
cli_pass="hunter22secret"

# 사용법: run_hook <stdin 문자열> [추가 인자...] — stdout을 $out에 받고 exit 코드를 rc에 남긴다.
run_hook() {
    local input="$1"; shift
    rc=0
    printf '%s' "$input" | python3 "$hook" architect "$project" "$@" >"$out" 2>"$test_dir/err" || rc=$?
    [ "$rc" = 0 ] || fail "exit 코드 $rc (입력: $input)"
    [ ! -s "$out" ] || fail "stdout이 비어 있지 않음: $(cat "$out")"
}

# ── 1. stdout은 항상 비어 있다 ────────────────────────────────
run_hook '{"session_id":"s1","prompt":"hello world"}'
run_hook '{"session_id":"s1","tool_name":"Bash","tool_input":{"command":"ls"}}'
run_hook '{"session_id":"s1","tool_name":"Bash","tool_input":{"command":"ls"}}' --quiet

# ── 2. 시크릿 마스킹 ──────────────────────────────────────────
run_hook "{\"session_id\":\"s2\",\"prompt\":\"use $ant_key now\"}"
run_hook "{\"session_id\":\"s2\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"export GITHUB_TOKEN=$gh_token\"}}"
run_hook "{\"session_id\":\"s2\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"curl -H \\\"Authorization: Bearer $bearer\\\" https://x\"}}"
run_hook "{\"session_id\":\"s2\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"git clone https://user:$url_pass@host/x\"}}"
run_hook "{\"session_id\":\"s2\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"deploy --password $cli_pass\"}}"

[ -f "$log" ] || fail "로그 파일이 없음"
for secret in "$gh_token" "$bearer" "$ant_key" "$url_pass" "$cli_pass"; do
    ! grep -qF -- "$secret" "$log" || fail "시크릿 원문이 로그에 남음: ${secret:0:8}..."
done
grep -qF '***' "$log" || fail "마스킹 표식이 없음"

# ── 3. .env 접근 명령은 명령 자체를 남기지 않는다 ─────────────
run_hook '{"session_id":"s3","tool_name":"Bash","tool_input":{"command":"cat .env.local"}}'
grep -qF '[redacted: .env 접근 명령]' "$log" || fail ".env 명령이 placeholder로 기록되지 않음"
! grep -qF 'cat .env.local' "$log" || fail ".env 명령 원문이 로그에 남음"

# ── 4. Edit 입력은 경로와 길이만 남긴다 ───────────────────────
run_hook '{"session_id":"s4","tool_name":"Edit","tool_input":{"file_path":"a.py","old_string":"x","new_string":"yy"}}'
python3 -I - "$log" <<'PY' || fail "Edit 기록 형식이 맞지 않음"
import json, sys
rec = json.loads(open(sys.argv[1]).read().splitlines()[-1])
inp = rec["input"]
assert inp["file_path"] == "a.py", inp
assert inp["old_string_len"] == 1 and inp["new_string_len"] == 2, inp
assert "old_string" not in inp and "new_string" not in inp, inp
PY

# ── 5. 권한과 자체 .gitignore ─────────────────────────────────
mode="$(stat -c '%a' "$log")"
[ "$mode" = 600 ] || fail "로그 권한이 600이 아님: $mode"
[ "$(cat "$project/.team-logs/.gitignore")" = '*' ] || fail ".gitignore 내용이 '*'가 아님"

# ── 6. 잘못된 JSON이어도 exit 0 ───────────────────────────────
run_hook 'not json at all'

printf '통과: log_hook_test\n'
