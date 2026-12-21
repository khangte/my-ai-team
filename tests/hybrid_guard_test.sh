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
echo 'PASS: hybrid_guard_test'
