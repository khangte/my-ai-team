"""팀 실행의 모델 사용량을 공급자별, 부모와 자식별로 모은다.

사용법:
  collect <프로젝트> <시작 epoch> [<끝 epoch>] [--claude-root 디렉터리]   JSON 한 줄 (비교 실행용)
  task    <프로젝트> <Task ID> [--claude-root 디렉터리]                   Task 구간의 사용량과 예산 경고

구간은 기록 안의 이벤트 시각으로 정한다(파일 수정 시각이 아님). 구간 밖 이벤트는 세지 않는다.
Claude: ~/.claude/projects/<인코딩한 경로> 아래에서 .team/_runtime/claude-sessions에 기록된 세션 ID의 jsonl만 센다. 자식은 <ID>/subagents/ 아래다.
  스트리밍 기록은 같은 메시지 ID의 사용량을 여러 줄에 남기고 마지막 줄이 최종값이다. 메시지 ID마다 마지막 값만 센다.
  cwd가 있으면 프로젝트 안이어야 한다.
Codex: <프로젝트>/.team/*/.codex-home/sessions 아래 rollout의 누적 token_count. 구간 끝의 누적값에서 구간 시작 전 누적값을 뺀다.
  session_meta의 thread_source가 subagent면 자식이다. reasoning_in_output은 output에 이미 포함된 내역이다.
task: snapshot start가 남긴 작업 기록(team-approvals/<task>.task.json)의 첫 start 시각부터 지금까지를 센다.
  예산(snapshot start --budget 토큰)이 있으면 80% 이상에서 경고, 100% 이상에서 초과를 알린다(종료 코드 3).
  같은 시간에 진행한 다른 Task의 사용량도 그 구간에 들어간다.
"""

import datetime
import glob
import json
import os
import re
import subprocess
import sys
import time

CLAUDE_KEYS = ("fresh_input", "cache_read", "cache_write", "output")
CODEX_KEYS = ("input", "cached_input", "output", "reasoning_in_output")


def epoch(text):
    try:
        return datetime.datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp()
    except (AttributeError, ValueError):
        return None


def inside(path, root):
    path, root = os.path.realpath(path), os.path.realpath(root)
    return path == root or path.startswith(root + os.sep)


def claude_usage(project, since, until, root):
    key = re.sub(r"[^A-Za-z0-9]", "-", os.path.realpath(project))
    total = {"parent": dict.fromkeys(CLAUDE_KEYS, 0), "children": dict.fromkeys(CLAUDE_KEYS, 0), "files": 0, "child_files": 0}
    # 팀이 기동하며 기록한 세션 ID(.team/_runtime/claude-sessions)의 기록과 그 자식만 센다. 같은 폴더의 다른 세션은 뺀다.
    try:
        with open(os.path.join(project, ".team", "_runtime", "claude-sessions"), encoding="utf-8") as handle:
            ids = {line.strip() for line in handle if line.strip()}
    except OSError:
        ids = set()
    folder = os.path.join(root, key)
    paths = []
    for sid in sorted(ids):
        paths.append(os.path.join(folder, sid + ".jsonl"))
        paths += glob.glob(os.path.join(glob.escape(folder), glob.escape(sid), "subagents", "**", "*.jsonl"), recursive=True)
    last = {}
    for path in paths:
        if not os.path.isfile(path):
            continue
        child = "subagents" in os.path.relpath(path, folder).split(os.sep)
        used = False
        with open(path, encoding="utf-8", errors="replace") as handle:
            for number, line in enumerate(handle):
                try:
                    entry = json.loads(line)
                except ValueError:
                    continue
                message = entry.get("message") if isinstance(entry, dict) else None
                usage = (message or {}).get("usage") if isinstance(message, dict) else None
                if not usage:
                    continue
                when = epoch(entry.get("timestamp"))
                if when is None or when < since or (until is not None and when > until):
                    continue
                if entry.get("cwd") and not inside(entry["cwd"], project):
                    continue
                used = True
                # 같은 메시지 ID는 마지막 기록(최종 사용량)으로 덮는다.
                last[message.get("id") or (path, number)] = (usage, child)
        if used:
            total["files"] += 1
            total["child_files"] += child
    for usage, child in last.values():
        bucket = total["children" if child else "parent"]
        bucket["fresh_input"] += usage.get("input_tokens", 0) or 0
        bucket["cache_read"] += usage.get("cache_read_input_tokens", 0) or 0
        bucket["cache_write"] += usage.get("cache_creation_input_tokens", 0) or 0
        bucket["output"] += usage.get("output_tokens", 0) or 0
    return total


def codex_counts(info):
    info = info or {}
    return {"input": info.get("input_tokens", 0) - info.get("cached_input_tokens", 0),
            "cached_input": info.get("cached_input_tokens", 0), "output": info.get("output_tokens", 0),
            "reasoning_in_output": info.get("reasoning_output_tokens", 0)}


def codex_usage(project, since, until):
    total = {"parent": dict.fromkeys(CODEX_KEYS, 0), "children": dict.fromkeys(CODEX_KEYS, 0), "files": 0, "child_files": 0}
    pattern = os.path.join(glob.escape(project), ".team", "*", ".codex-home", "sessions", "**", "*.jsonl")
    for path in glob.glob(pattern, recursive=True):
        child = False
        before = end = None
        with open(path, encoding="utf-8", errors="replace") as handle:
            for line in handle:
                if '"session_meta"' not in line and '"token_count"' not in line:
                    continue
                try:
                    entry = json.loads(line)
                except ValueError:
                    continue
                payload = entry.get("payload") or {}
                if entry.get("type") == "session_meta":
                    child = payload.get("thread_source") == "subagent"
                    continue
                if payload.get("type") != "token_count":
                    continue
                cumulative = (payload.get("info") or {}).get("total_token_usage")
                when = epoch(entry.get("timestamp"))
                if not cumulative or when is None:
                    continue
                if when < since:
                    before = cumulative
                elif until is None or when <= until:
                    end = cumulative
        if end is None:
            continue
        total["files"] += 1
        total["child_files"] += child
        bucket = total["children" if child else "parent"]
        start, finish = codex_counts(before), codex_counts(end)
        for k in CODEX_KEYS:
            bucket[k] += finish[k] - start[k]
    return total


def tokens(usage):
    """공급자 사용량의 합. Codex reasoning_in_output은 output에 포함돼 있어 더하지 않는다."""
    return sum(v for part in ("parent", "children") for k, v in (usage.get(part) or {}).items()
               if k != "reasoning_in_output")


def collect(project, since, until, root):
    return {"claude": claude_usage(project, since, until, root), "codex": codex_usage(project, since, until)}


def git(project, *args):
    return subprocess.run(["git", "-C", project, *args], capture_output=True, text=True).stdout.strip()


def task_report(project, task, root):
    if not re.fullmatch(r"[A-Za-z0-9_-][A-Za-z0-9._-]{0,63}", task):
        sys.exit(f"Task ID 형식이 아니다: {task}")
    common = git(project, "rev-parse", "--path-format=absolute", "--git-common-dir")
    top = git(project, "rev-parse", "--show-toplevel") or project
    try:
        with open(os.path.join(common, "team-approvals", task + ".task.json"), encoding="utf-8") as handle:
            meta = json.load(handle)
    except (OSError, ValueError):
        sys.exit(f"{task}: 작업 기록이 없다. snapshot start --task {task} --kind ...로 시작한다")
    starts = [epoch(e["time"]) for e in meta.get("log", []) if e.get("action") == "start"]
    if not starts:
        sys.exit(f"{task}: start 기록이 없다")
    since = min(s for s in starts if s is not None)
    # 시계가 앞선 기록(미래 시각)은 Task 구간이 아니다. 지금까지만 센다.
    usage = collect(top, since, time.time(), root)
    print(f"Task {task}: {datetime.datetime.fromtimestamp(since, datetime.timezone.utc).isoformat(timespec='seconds')} 이후 "
          f"{int((time.time() - since) // 60)}분")
    for provider, data in usage.items():
        for part, label in (("parent", "부모"), ("children", "자식")):
            counts = data[part]
            detail = ", ".join(f"{k} {v}" for k, v in counts.items())
            print(f"  {provider} {label}: 합 {sum(v for k, v in counts.items() if k != 'reasoning_in_output')} ({detail})")
    spent = sum(tokens(u) for u in usage.values())
    budget = meta.get("budget")
    if budget is None:
        print(f"  전체 {spent} 토큰, 예산 없음")
        return 0
    if isinstance(budget, bool) or not isinstance(budget, int) or budget <= 0:
        print(f"  전체 {spent} 토큰, 예산 값이 잘못됐다({budget!r}). 1 이상이어야 한다", file=sys.stderr)
        return 2
    ratio = spent / budget
    print(f"  전체 {spent} / 예산 {budget} 토큰 ({ratio:.0%})")
    if ratio >= 1:
        print(f"  초과: 예산을 다 썼다. 새 자식 호출과 재검증을 멈추고 snapshot hold로 사용자 결정을 받는다")
        return 3
    if ratio >= 0.8:
        print(f"  경고: 예산의 80% 이상을 썼다. 남은 단계와 범위를 줄일지 사용자에게 알린다")
    return 0


def main(argv):
    root = os.path.expanduser("~/.claude/projects")
    if "--claude-root" in argv:
        i = argv.index("--claude-root")
        root = argv[i + 1]
        argv = argv[:i] + argv[i + 2:]
    if len(argv) in (3, 4) and argv[0] == "collect":
        until = float(argv[3]) if len(argv) == 4 else None
        print(json.dumps(collect(argv[1], float(argv[2]), until, root)))
        return 0
    if len(argv) == 3 and argv[0] == "task":
        return task_report(argv[1], argv[2], root)
    sys.exit(__doc__)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
