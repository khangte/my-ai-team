#!/bin/bash
# 하이브리드 자식 차단 훅(bin/child-guard)과 team-lead Playwright 배정을 검사한다. 실제 CLI와 tmux를 쓰지 않는다.
set -euo pipefail
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
guard() { # <agent_id 또는 빈 값> <명령> : 종료 코드를 출력한다
    local rc=0
    python3 -I -c 'import json,sys; e={"tool_name":"Bash","tool_input":{"command":sys.argv[2]}}; e.update({"agent_id":sys.argv[1],"agent_type":"hybrid-backend"} if sys.argv[1] else {}); print(json.dumps(e))' "$1" "$2" |
        "$repo_dir/bin/child-guard" 2>/dev/null || rc=$?
    echo "$rc"
}

# ① 자식(agent_id 있음)의 전송, tmux, 판정 기록, 커밋, push는 래퍼나 하위 셸 안에 있어도 거부한다.
for c in 'say :0.0 hi' '/opt/ai-setup/bin/say team-lead "done"' 'cd /p && tmux send-keys -t 1 x Enter' \
         'SAY_NOWAIT=1 say code-reviewer x' 'rtk say x' 'snapshot record --task T --stage review --expect x a' \
         'snapshot start --task T --kind small' 'git -C /p commit -m x' 'env A=1 git push origin main' \
         'bash -c "say x"' 'echo "$(say x)"' 'true; git commit -qm x'; do
    [ "$(guard a1 "$c")" = 2 ] || fail "① 자식 명령이 통과함: $c"
done
# ② 읽기, 테스트, 식별자 조회와 단어가 겹치는 명령은 통과한다.
for c in 'git status' 'git diff HEAD' 'grep -n say file' 'echo tmux' 'essay.sh' 'snapshot id a.txt' 'snapshot status --task T' \
         'python3 -m pytest -q | tail -5' 'git log --grep commit'; do
    [ "$(guard a1 "$c")" = 0 ] || fail "② 자식 명령이 잘못 막힘: $c"
done
# ③ 부모(agent_id 없음)의 호출과 Bash가 아닌 입력은 그대로 통과한다.
[ "$(guard '' 'say code-reviewer x')" = 0 ] || fail '③ 부모 전송이 막힘'
[ "$(echo '{"agent_id":"a1","tool_input":{"file_path":"x"}}' | "$repo_dir/bin/child-guard"; echo $?)" = 0 ] || fail '③ 명령 없는 입력이 막힘'
[ "$(echo 'not json' | "$repo_dir/bin/child-guard"; echo $?)" = 0 ] || fail '③ 잘못된 입력에서 실패'
# Codex는 명령을 배열로 줄 수 있다.
[ "$(echo '{"agent_id":"a1","tool_input":{"command":["bash","-lc","say x"]}}' | "$repo_dir/bin/child-guard" 2>/dev/null; echo $?)" = 2 ] \
    || fail '③ 배열 명령의 전송이 통과함'

# ④ 하이브리드 team-lead에만 Playwright를 더한다(web-qa 자식의 화면 증거용). 6인 구성 배정은 그대로다.
block="$(sed -n '/^# 하이브리드 team-lead는 화면 증거/,/^fi$/p' "$repo_dir/setup-team.sh")"
[ -n "$block" ] || fail '④ setup-team.sh에서 Playwright 배정 블록을 찾지 못함'
assign() { TEAM_MODE="$1" bash -c 'declare -A CLAUDE_PLUGIN_ROLES=(["playwright@claude-plugins-official"]="$2"); '"$block"'
    printf "%s" "${CLAUDE_PLUGIN_ROLES[playwright@claude-plugins-official]}"' _ "$1" "$2"; }
[ "$(assign hybrid 'frontend-developer uiux-designer')" = 'frontend-developer uiux-designer team-lead' ] || fail '④ 하이브리드 team-lead 배정 없음'
[ "$(assign hybrid 'team-lead')" = 'team-lead' ] || fail '④ 중복 배정'
[ "$(assign hybrid '*')" = '*' ] || fail '④ 전체 배정을 바꿈'
[ "$(assign six 'frontend-developer uiux-designer')" = 'frontend-developer uiux-designer' ] || fail '④ 6인 구성 배정이 바뀜'
# ⑤ Claude 자식과 Codex 자식 모두 Codex 워커를 부를 수 없다. 부모 리드는 부른다.
[ "$(guard a1 'codex-worker hybrid-ui-designer --task T --brief b.md')" = 2 ] || fail '⑤ 자식의 codex-worker가 통과함'
[ "$(guard a1 'cd /p && /opt/ai-setup/bin/codex-worker hybrid-ui-designer --task T')" = 2 ] || fail '⑤ 경로 붙은 codex-worker가 통과함'
[ "$(guard '' 'codex-worker hybrid-ui-designer --task T --brief b.md')" = 0 ] || fail '⑤ 부모의 codex-worker가 막힘'

# ⑥ hybrid-frontend는 claude-sonnet-5-5 고정이다. Agent 호출의 다른 model 인자와 전역 자식 모델 덮어쓰기를 거부한다.
agent_call() { # <subagent_type> <model 또는 빈 값> [CLAUDE_CODE_SUBAGENT_MODEL]
    local rc=0
    python3 -I -c 'import json,sys; i={"subagent_type":sys.argv[1],"prompt":"x"}; i.update({"model":sys.argv[2]} if sys.argv[2] else {}); print(json.dumps({"tool_name":"Agent","tool_input":i}))' "$1" "$2" |
        env ${3:+CLAUDE_CODE_SUBAGENT_MODEL="$3"} "$repo_dir/bin/child-guard" 2>/dev/null || rc=$?
    echo "$rc"
}
[ "$(agent_call hybrid-frontend '')" = 0 ] || fail '⑥ model 없는 hybrid-frontend 호출이 막힘'
[ "$(agent_call hybrid-frontend claude-sonnet-5-5)" = 0 ] || fail '⑥ 고정 모델과 같은 인자가 막힘'
for m in opus haiku sonnet claude-opus-5-5; do
    [ "$(agent_call hybrid-frontend "$m")" = 2 ] || fail "⑥ hybrid-frontend가 $m로 바뀜"
done
[ "$(agent_call hybrid-frontend '' claude-opus-5-5)" = 2 ] || fail '⑥ CLAUDE_CODE_SUBAGENT_MODEL 덮어쓰기가 통과함'
[ "$(agent_call hybrid-frontend '' claude-sonnet-5-5)" = 0 ] || fail '⑥ 같은 모델의 전역 지정이 막힘'
[ "$(agent_call hybrid-backend opus)" = 0 ] || fail '⑥ 고정하지 않은 자식의 model 인자가 막힘'
grep -qx 'model: claude-sonnet-5-5' "$repo_dir/team/hybrid/agents/claude/hybrid-frontend.md" || fail '⑥ hybrid-frontend 정의의 모델 고정 없음'
grep -qF '"hybrid-frontend": "claude-sonnet-5-5"' "$repo_dir/lib/team-child-guard.py" || fail '⑥ 훅의 고정 모델이 정의와 다름'

# ⑦ 하이브리드 code-reviewer에 Playwright를 더한다(Design QA 자식이 실제 화면을 연다). 6인 구성은 그대로다.
block="$(sed -n '/^# 하이브리드 code-reviewer는 ui-review/,/^fi$/p' "$repo_dir/setup-team.sh")"
[ -n "$block" ] || fail '⑦ setup-team.sh에서 Codex Playwright 배정 블록을 찾지 못함'
cassign() { TEAM_MODE="$1" CODEX_PLAYWRIGHT_ROLES="$2" bash -c "$block"'
    printf "%s" "$CODEX_PLAYWRIGHT_ROLES"'; }
[ "$(cassign hybrid 'frontend-developer uiux-designer')" = 'frontend-developer uiux-designer code-reviewer' ] || fail '⑦ 하이브리드 code-reviewer 배정 없음'
[ "$(cassign hybrid '')" = 'code-reviewer' ] || fail '⑦ 빈 배정에서 code-reviewer 없음'
[ "$(cassign hybrid 'code-reviewer')" = 'code-reviewer' ] || fail '⑦ 중복 배정'
[ "$(cassign hybrid '*')" = '*' ] || fail '⑦ 전체 배정을 바꿈'
[ "$(cassign six 'frontend-developer uiux-designer')" = 'frontend-developer uiux-designer' ] || fail '⑦ 6인 구성 배정이 바뀜'
grep -q '^model = "gpt-6.3-astra"$' "$repo_dir/team/hybrid/agents/codex/hybrid-design-qa.toml" || fail '⑦ Design QA 모델이 Astra가 아님'
echo 'PASS: hybrid_guard_test'
