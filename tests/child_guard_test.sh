#!/bin/bash
# 자식 차단 훅(bin/child-guard)을 검사한다. 실제 CLI와 tmux를 쓰지 않는다.
set -euo pipefail
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
guard() { # <agent_id 또는 빈 값> <명령> : 종료 코드를 출력한다
    local rc=0
    python3 -I -c 'import json,sys; e={"tool_name":"Bash","tool_input":{"command":sys.argv[2]}}; e.update({"agent_id":sys.argv[1],"agent_type":"implementer"} if sys.argv[1] else {}); print(json.dumps(e))' "$1" "$2" |
        "$repo_dir/bin/child-guard" 2>/dev/null || rc=$?
    echo "$rc"
}

# ① 자식(agent_id 있음)의 전송, tmux, 판정 기록, 커밋, push는 래퍼나 하위 셸 안에 있어도 거부한다.
for c in 'say :0.0 hi' '/opt/ai-setup/bin/say claude "done"' 'cd /p && tmux send-keys -t 1 x Enter' \
         'SAY_NOWAIT=1 say codex x' 'snapshot record --task T --stage review --expect x a' \
         'snapshot start --task T --kind small' 'git -C /p commit -m x' 'git --config-env user.name=A commit -m x' 'env A=1 git push origin main' \
         'bash -c "say x"' 'echo "$(say x)"' 'true; git commit -qm x'; do
    [ "$(guard a1 "$c")" = 2 ] || fail "① 자식 명령이 통과함: $c"
done
# ② 읽기, 테스트, 식별자 조회와 단어가 겹치는 명령은 통과한다.
for c in 'git status' 'git diff HEAD' 'grep -n say file' 'echo tmux' 'essay.sh' 'snapshot id a.txt' 'snapshot status --task T' \
         'python3 -m pytest -q | tail -5' 'git log --grep commit'; do
    [ "$(guard a1 "$c")" = 0 ] || fail "② 자식 명령이 잘못 막힘: $c"
done
# ③ 부모(agent_id 없음)의 호출과 Bash가 아닌 입력은 그대로 통과한다.
[ "$(guard '' 'say codex x')" = 0 ] || fail '③ 부모 전송이 막힘'
[ "$(echo '{"agent_id":"a1","tool_input":{"file_path":"x"}}' | "$repo_dir/bin/child-guard"; echo $?)" = 0 ] || fail '③ 명령 없는 입력이 막힘'
[ "$(echo 'not json' | "$repo_dir/bin/child-guard"; echo $?)" = 0 ] || fail '③ 잘못된 입력에서 실패'
# Codex는 명령을 배열로 줄 수 있다.
[ "$(echo '{"agent_id":"a1","tool_input":{"command":["bash","-lc","say x"]}}' | "$repo_dir/bin/child-guard" 2>/dev/null; echo $?)" = 2 ] \
    || fail '③ 배열 명령의 전송이 통과함'

# ⑤ bin/guard/git: 1번 파인(TEAM_GIT_COMMIT=1)은 commit만 허용하고 나머지 커밋 계열은 막는다. 환경변수가 없으면 commit도 막는다.
g=$(mktemp -d); trap 'rm -rf "$g"' EXIT
git init -q "$g/r"; git -C "$g/r" config user.email t@t; git -C "$g/r" config user.name t; echo a > "$g/r/f"
gg() { env "$@" PATH="$repo_dir/bin/guard:$PATH" git -C "$g/r" "${GITARGS[@]}"; }
GITARGS=(add f); gg TEAM_X=1 || fail '⑤ guard가 add를 막음'
GITARGS=(commit -qm x); ! gg TEAM_X=1 2>/dev/null || fail '⑤ 환경변수 없이 commit이 통과함'
[ -z "$(git -C "$g/r" log --oneline 2>/dev/null)" ] || fail '⑤ 막았는데 커밋이 생김'
# index를 공유하므로 1번 파인의 경로 없는 commit은 막는다. 0번 파인이 stage한 o가 섞이면 안 된다.
echo o > "$g/r/o"; git -C "$g/r" add o
for a in "commit -qm x" "commit -qm x --" "commit -qam x"; do
    read -ra GITARGS <<< "$a"; ! gg TEAM_GIT_COMMIT=1 2>/dev/null || fail "⑤ 경로 없는 '$a'가 통과함"
done
GITARGS=(commit -qm x -- f); gg TEAM_GIT_COMMIT=1 || fail '⑤ 1번 파인의 commit이 막힘'
[ "$(git -C "$g/r" log --oneline | wc -l)" = 1 ] || fail '⑤ 1번 파인의 commit이 만들어지지 않음'
[ "$(git -C "$g/r" show --name-only --format= HEAD)" = f ] || fail '⑤ 1번 파인 커밋에 stage된 다른 파일이 섞임'
for c in merge cherry-pick revert am rebase pull commit-tree; do
    GITARGS=("$c" HEAD); ! gg TEAM_GIT_COMMIT=1 2>/dev/null || fail "⑤ 1번 파인에서 $c가 통과함"
done
GITARGS=(status); gg TEAM_X=1 >/dev/null || fail '⑤ guard가 status를 막음'
mkdir "$g/guard2"; cp "$repo_dir/bin/guard/git" "$g/guard2/git"
PATH="$g/guard2:$repo_dir/bin/guard:$PATH" timeout 10 git -C "$g/r" status >/dev/null || fail '⑤ guard 사본 둘이 PATH에 있을 때 git이 실패하거나 멈춤'
# 자식(agent_id)의 commit과 push는 TEAM_GIT_COMMIT을 물려받아도 child-guard 훅이 막는다.
[ "$(guard a1 'TEAM_GIT_COMMIT=1 git commit -m x -- f')" = 2 ] || fail '⑤ 자식의 commit이 통과함'

# setup은 codex 파인에만 TEAM_GIT_COMMIT=1을 주고, sandbox 모드에서는 git 공통 디렉터리를 쓰기 가능하게 한다.
grep -qF '[ "$role" != codex ] || commit_env="export TEAM_GIT_COMMIT=1 && "' "$repo_dir/setup-team.sh" || fail '⑤ setup이 codex 파인에만 TEAM_GIT_COMMIT을 주지 않음'
grep -qF 'sandbox_workspace_write.writable_roots=' "$repo_dir/setup-team.sh" || fail '⑤ sandbox 모드의 .git 쓰기 옵션 없음'

# ⑥ implementer는 sonnet 고정이다. Agent 호출의 다른 model 인자와 전역 자식 모델 덮어쓰기를 거부한다.
agent_call() { # <subagent_type> <model 또는 빈 값> [CLAUDE_CODE_SUBAGENT_MODEL]
    local rc=0
    python3 -I -c 'import json,sys; i={"subagent_type":sys.argv[1],"prompt":"x"}; i.update({"model":sys.argv[2]} if sys.argv[2] else {}); print(json.dumps({"tool_name":"Agent","tool_input":i}))' "$1" "$2" |
        env ${3:+CLAUDE_CODE_SUBAGENT_MODEL="$3"} "$repo_dir/bin/child-guard" 2>/dev/null || rc=$?
    echo "$rc"
}
[ "$(agent_call implementer '')" = 0 ] || fail '⑥ model 없는 implementer 호출이 막힘'
[ "$(agent_call implementer sonnet)" = 0 ] || fail '⑥ 고정 모델과 같은 인자가 막힘'
for m in opus haiku claude-sonnet-5-5 claude-opus-5-5; do
    [ "$(agent_call implementer "$m")" = 2 ] || fail "⑥ implementer가 $m로 바뀜"
done
[ "$(agent_call implementer '' claude-opus-5-5)" = 2 ] || fail '⑥ CLAUDE_CODE_SUBAGENT_MODEL 덮어쓰기가 통과함'
[ "$(agent_call implementer '' sonnet)" = 0 ] || fail '⑥ 같은 모델의 전역 지정이 막힘'
[ "$(agent_call researcher opus)" = 0 ] || fail '⑥ 고정하지 않은 자식의 model 인자가 막힘'
grep -qx 'model: sonnet' "$repo_dir/.claude/agents/implementer.md" || fail '⑥ implementer 정의의 모델 고정 없음'
# 고정값은 훅 cwd의 정의 파일 model: 줄을 따라간다.
tmp_cwd="$(mktemp -d)"; mkdir -p "$tmp_cwd/.claude/agents"; printf -- '---\nmodel: claude-opus-5-5\n---\n' > "$tmp_cwd/.claude/agents/implementer.md"
[ "$(python3 -I -c 'import json,sys; print(json.dumps({"tool_name":"Agent","cwd":sys.argv[1],"tool_input":{"subagent_type":"implementer","model":"claude-sonnet-5-5"}}))' "$tmp_cwd" | "$repo_dir/bin/child-guard" 2>/dev/null; echo $?)" = 2 ] || fail '⑥ cwd 정의의 고정 모델을 따르지 않음'
rm -rf "$tmp_cwd"

# ⑦ Design QA 자식의 모델 고정(codex 파인은 항상 Playwright MCP를 가진다).
grep -q '^model = "gpt-6.3-astra"$' "$repo_dir/.codex/agents/design-qa.toml" || fail '⑦ Design QA 모델이 Astra가 아님'
echo 'PASS: child_guard_test'
