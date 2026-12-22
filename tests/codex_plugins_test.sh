#!/bin/bash
# Codex 역할 홈의 플러그인 설치 상태 표시(목록 전체, 이미 설치됨 분기)와 config.toml 내용을 검증한다.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bash -n "$repo_dir/setup-team.sh" "$repo_dir/team/config.codex.sh"
source "$repo_dir/tests/lib.sh"
load_functions write_codex_role_plugins codex_plugin_cache link_codex_base_assets prepare_codex_role_home
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
base_codex_home="$test_dir/base"; TEAM_SKILLS_ROOT="$test_dir/team"
YELLOW='' RED='' NC=''
CODEX_PLUGINS=(sample@local other@local)

codex() {
    # 실제 설치 없이 인증, 설치 호출을 기록하고 실패를 재현한다.
    printf '%s %s\n' "$CODEX_HOME" "$*" >> "$test_dir/calls"
    if [ "$1 $2" = 'plugin add' ]; then
        return "${install_exit:-0}"
    fi
}

# 목록 전체를 역할 홈에 설치한다(scope 옵션은 없다).
: > "$test_dir/calls"
output="$(prepare_codex_role_home codex "$test_dir/home")"
[[ "$output" == *'✅  sample@local 새로 설치됨'* && "$output" == *'✅  other@local 새로 설치됨'* ]]
grep -qF "$test_dir/home plugin add sample@local" "$test_dir/calls"
grep -qF "$test_dir/home plugin add other@local" "$test_dir/calls"

# 이미 설치돼 있으면(plugin.json이 있는 캐시) "이미 설치됨"만 출력하고 설치 명령을 부르지 않는다.
for p in sample other; do
    mkdir -p "$test_dir/home/plugins/cache/local/$p/1.0/.codex-plugin"
    printf '{}\n' > "$test_dir/home/plugins/cache/local/$p/1.0/.codex-plugin/plugin.json"
done
: > "$test_dir/calls"
output="$(prepare_codex_role_home codex "$test_dir/home")"
[[ "$output" == *'ℹ️  sample@local 이미 설치됨'* && "$output" == *'ℹ️  other@local 이미 설치됨'* ]]
[[ "$output" != *'✅'* ]]
! grep -qF 'plugin add' "$test_dir/calls"

# 설치 실패는 경고만 하고 성공으로 표시하지 않는다.
install_exit=1
output="$(prepare_codex_role_home codex "$test_dir/failed" 2>&1)"
[[ "$output" == *'Codex 플러그인 설치 실패: sample@local'* ]]
[[ "$output" != *'✅'* ]]

# ── config.toml: 저장소 목록 전체와 Playwright MCP를 켠다 ──
(
    source "$repo_dir/team/config.codex.sh"
    base_codex_home="$test_dir/no-base"   # 상속할 기본 설정 없음
    write_codex_role_plugins "$test_dir/codex"
    python3 - "$test_dir" "${CODEX_PLUGINS[@]}" <<'PY'
import pathlib
import sys
import tomllib

root = pathlib.Path(sys.argv[1])
config = tomllib.loads((root / 'codex' / 'config.toml').read_text())
plugins = config['plugins']
assert plugins.pop('_default') == {'enabled': False}
assert set(plugins) == set(sys.argv[2:]) and len(plugins) == 5, plugins
assert all(item == {'enabled': True} for item in plugins.values())
server = config['mcp_servers']['playwright']
assert server['command'] == 'npx' and server['args'] == ['-y', '@playwright/mcp@latest']
assert server['env'] == {'PLAYWRIGHT_MCP_HEADLESS': 'true', 'PLAYWRIGHT_MCP_BROWSER': 'chromium'}
PY
)

printf 'Codex 플러그인 설정, 설치 상태 테스트 통과\n'
