"""팀의 자식 에이전트가 부모를 건너뛰는 명령을 쓰지 못하게 막는 PreToolUse 훅.

Claude Code와 Codex는 자식의 도구 호출에만 agent_id를 붙인다(부모 호출에는 없다). 자식이면
파인 간 전송(say, tmux), 판정 기록(snapshot start/record/hold/release), 커밋과 push를 거부한다.
결과는 부모에게 돌려주고, 전송과 판정은 부모가 한다. 거부는 종료 코드 2와 stderr 사유로 알린다(두 CLI 공통).
"""

import json
import os
import re
import shlex
import sys

# 명령 앞에 붙어 실제 실행 파일을 가리는 래퍼. 그 뒤 단어를 실행 파일로 본다.
WRAPPERS = {"command", "exec", "env", "rtk", "nohup", "time", "timeout", "sudo", "xargs"}
SHELLS = {"sh", "bash", "zsh", "dash"}


def simple_commands(text, depth=0):
    """명령 문자열을 단순 명령(단어 목록)으로 나눈다. sh -c와 $(...) 안쪽도 한 단계씩 연다."""
    if depth > 3:
        return []
    for inner in re.findall(r"\$\(([^()]*)\)|`([^`]*)`", text):
        yield from simple_commands("".join(inner), depth + 1)
    try:
        lexer = shlex.shlex(text, posix=True, punctuation_chars=";&|()\n")
        lexer.whitespace_split = True
        tokens = list(lexer)
    except ValueError:
        tokens = text.split()
    words = []
    for token in tokens + [";"]:
        if token and set(token) <= set(";&|()\n"):
            if words:
                yield words
                # sh -c, bash -lc처럼 c가 든 짧은 옵션 뒤 인자가 실행할 명령이다.
                flags = [i for i, w in enumerate(words[:-1]) if re.fullmatch(r"-[a-z]*c[a-z]*", w)]
                if os.path.basename(words[0]) in SHELLS and flags:
                    yield from simple_commands(words[flags[0] + 1], depth + 1)
            words = []
            continue
        if not words and (re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=.*", token) or token in WRAPPERS):
            continue
        words.append(token)


def blocked(words):
    name = os.path.basename(words[0])
    if name in ("say", "tmux"):
        return f"파인 간 전송과 tmux 조작({name})은 부모만 한다"
    if name == "snapshot" and len(words) > 1 and words[1] in ("start", "record", "hold", "release"):
        return "판정 기록은 부모만 한다"
    if name == "git":
        rest = words[1:]
        while rest and rest[0].startswith("-"):
            # -C 경로, -c 키=값처럼 값을 받는 전역 옵션은 값까지 건너뛴다.
            rest = rest[2:] if rest[0] in ("-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env") else rest[1:]
        if rest and rest[0] in ("commit", "push"):
            return "커밋과 push는 부모(파인)만 한다"
    return None


# 모델을 고정한 Claude 자식. 사용자가 정한 모델이라 Agent 호출의 model 인자나 CLAUDE_CODE_SUBAGENT_MODEL로 바꾸지 못한다.
# 고정값은 정의 파일(.claude/agents/<이름>.md)의 model: 줄에서 읽는다. 훅 cwd 아래를 먼저 보고 없으면 이 저장소 것을 쓴다.
PINNED_AGENTS = ("frontend",)


def pinned_model(event, name):
    if name not in PINNED_AGENTS:
        return None
    for base in (event.get("cwd") or "", os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")):
        try:
            with open(os.path.join(base, ".claude", "agents", f"{name}.md"), encoding="utf-8") as definition:
                found = re.search(r"^model:\s*(\S+)", definition.read(), re.M)
        except OSError:
            continue
        return found.group(1) if found and found.group(1) != "inherit" else None
    return None


def pinned_model_violation(event, pinned):
    tool_input = event.get("tool_input") or {}
    if event.get("tool_name") not in ("Agent", "Task") or not pinned:
        return None
    if tool_input.get("model") not in (None, "", pinned):
        return f"model 인자({tool_input['model']})를 빼고 호출한다"
    override = os.environ.get("CLAUDE_CODE_SUBAGENT_MODEL")
    if override and override != pinned:
        return f"CLAUDE_CODE_SUBAGENT_MODEL={override}가 고정 모델을 덮는다"
    return None


def main():
    try:
        event = json.load(sys.stdin)
    except ValueError:
        return 0
    subagent = (event.get("tool_input") or {}).get("subagent_type")
    pinned = pinned_model(event, subagent)
    reason = pinned_model_violation(event, pinned)
    if reason:
        print(f"{subagent}는 {pinned} 고정이다: {reason}", file=sys.stderr)
        return 2
    if not event.get("agent_id"):
        return 0
    command = (event.get("tool_input") or {}).get("command")
    if isinstance(command, list):
        command = shlex.join(map(str, command))
    if not isinstance(command, str):
        return 0
    for words in simple_commands(command):
        reason = blocked(words)
        if reason:
            print(f"자식 에이전트 차단: {reason}. 결과를 부모에게 반환한다 ({event.get('agent_type') or '-'})", file=sys.stderr)
            return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
