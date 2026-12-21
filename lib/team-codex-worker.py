"""하이브리드 team-lead가 Codex 워커(team/hybrid/workers/<이름>.toml)를 codex exec로 한 번 실행한다.

사용법: codex-worker <워커> --task <Task_ID> [--brief <파일>|-] [--project <경로>]
  요청 본문은 --brief 파일이나 표준 입력으로 받는다. 워커 정의의 model, model_reasoning_effort, sandbox_mode를
  명시 인자로 넘긴다. 워커 홈의 config.toml은 매번 플러그인 끔으로 다시 쓰므로 사용자 기본 설정이 끼어들지 않는다.

분리:
  - 파인도 Claude 자식도 아니다. CODEX_HOME은 <프로젝트>/.team/codex-worker/.codex-home(인증만 기본 홈에서 연결)이라
    code-reviewer 파인의 홈, 세션 기록과 섞이지 않는다. team usage는 이 홈의 사용량을 Codex로 센다.
  - TMUX, TMUX_PANE, say 상태 경로를 지운 환경에서 돌리고 PATH 앞에 커밋 차단 git(bin/guard)을 둔다.
    TEAM_WORKER=<워커>가 있으면 snapshot이 판정 기록을 거부한다. 워커 안에서 codex-worker를 다시 부를 수 없다.
  - 호출자는 team-lead 파인(또는 tmux 밖의 시험 실행)만이다. Claude 자식은 child-guard 훅이 막는다.

기록: <git 공통 디렉터리>/team-workers/<Task>.jsonl에 실행마다 워커, 모델, 종료 코드, thread_id, 바뀐 경로,
  로그(--json 이벤트)와 마지막 응답 경로를 한 줄로 남긴다. 리뷰어는 이 기록으로 작성자가 Codex 워커였는지 본다.
"""

import argparse
import datetime
import hashlib
import json
import os
import re
import subprocess
import sys
import tomllib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORKERS = os.path.join(ROOT, "team", "hybrid", "workers")
NAME = re.compile(r"[A-Za-z0-9_-][A-Za-z0-9._-]{0,63}")


def git(project, *args):
    return subprocess.run(["git", "-C", project, *args], capture_output=True, text=True, check=True).stdout


def dirty(project):
    """추적, 미추적 변경 경로마다 내용 해시. 실행 전후를 비교해 워커가 바꾼 경로를 찾는다."""
    # .team(워커와 역할의 런타임 홈)은 작업 결과가 아니다.
    out = git(project, "status", "--porcelain=v1", "-z", "--untracked-files=all", "--", ".", ":(exclude).team")
    state, items = {}, out.split("\0")
    i = 0
    while i < len(items):
        entry = items[i]
        i += 1
        if len(entry) < 4:
            continue
        if entry[0] in "RC":
            i += 1  # 이름 바꾸기는 원래 경로가 뒤따른다.
        path = entry[3:]
        full = os.path.join(project, path)
        try:
            with open(full, "rb") as handle:
                state[path] = hashlib.sha256(handle.read()).hexdigest()
        except OSError:
            state[path] = "deleted"
    return state


def caller_role():
    pane = os.environ.get("TMUX_PANE")
    if not pane:
        return ""
    try:
        return subprocess.run(["tmux", "display-message", "-p", "-t", pane, "#{@role}"],
                              capture_output=True, text=True, timeout=10).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return ""


def prepare_home(home):
    os.makedirs(home, exist_ok=True)
    base = os.environ.get("CODEX_HOME") or os.path.expanduser("~/.codex")
    auth = os.path.join(base, "auth.json")
    link = os.path.join(home, "auth.json")
    if os.path.isfile(auth) and not os.path.lexists(link):
        os.symlink(os.path.realpath(auth), link)
    # 역할 홈과 같이 플러그인을 끈다. 모델, 추론, 샌드박스, 승인은 실행 인자가 정한다.
    with open(os.path.join(home, "config.toml"), "w", encoding="utf-8") as handle:
        handle.write("[plugins._default]\nenabled = false\n")


def thread_id(log):
    try:
        with open(log, encoding="utf-8", errors="replace") as handle:
            for line in handle:
                try:
                    event = json.loads(line)
                except ValueError:
                    continue
                if isinstance(event, dict) and event.get("thread_id"):
                    return event["thread_id"]
    except OSError:
        pass
    return None


def main(argv):
    parser = argparse.ArgumentParser(prog="codex-worker")
    parser.add_argument("worker")
    parser.add_argument("--task", required=True)
    parser.add_argument("--brief", default="-")
    parser.add_argument("--project", default=".")
    args = parser.parse_args(argv)
    for value, label in ((args.worker, "워커"), (args.task, "Task ID")):
        if not NAME.fullmatch(value):
            sys.exit(f"잘못된 {label}: {value}")
    if os.environ.get("TEAM_WORKER"):
        sys.exit(f"Codex 워커({os.environ['TEAM_WORKER']}) 안에서는 다른 워커를 부르지 않는다")
    role = caller_role()
    if role and role != "team-lead":
        sys.exit(f"codex-worker는 team-lead만 부른다 (호출 파인: {role})")
    spec_path = os.path.join(WORKERS, args.worker + ".toml")
    if not os.path.isfile(spec_path):
        names = sorted(f[:-5] for f in os.listdir(WORKERS) if f.endswith(".toml"))
        sys.exit(f"알 수 없는 워커: {args.worker} (있는 워커: {', '.join(names)})")
    with open(spec_path, "rb") as handle:
        spec = tomllib.load(handle)
    for key in ("model", "model_reasoning_effort", "sandbox_mode", "developer_instructions"):
        if not spec.get(key):
            sys.exit(f"{spec_path}: {key} 없음")
    if spec["sandbox_mode"] == "danger-full-access":
        sys.exit(f"{spec_path}: 워커는 샌드박스 없이 돌리지 않는다")

    brief = sys.stdin.read() if args.brief == "-" else open(args.brief, encoding="utf-8").read()
    if not brief.strip():
        sys.exit("요청 본문이 비었다 (--brief 파일 또는 표준 입력)")
    project = git(args.project, "rev-parse", "--show-toplevel").strip()
    common = git(project, "rev-parse", "--path-format=absolute", "--git-common-dir").strip()
    log_dir = os.path.join(common, "team-workers", args.task)
    os.makedirs(log_dir, exist_ok=True)
    stamp = datetime.datetime.now().strftime("%Y%m%dT%H%M%S") + f"-{os.getpid()}"
    log, last = (os.path.join(log_dir, f"{stamp}-{args.worker}.{ext}") for ext in ("jsonl", "md"))
    home = os.path.join(project, ".team", "codex-worker", ".codex-home")
    prepare_home(home)

    prompt = (spec["developer_instructions"].strip() + "\n\n## 요청\n\n"
              + f"Task: {args.task}. Worker: {args.worker}. Project: {project}.\n\n" + brief.strip() + "\n")
    command = [os.environ.get("CODEX_WORKER_BIN", "codex"), "exec", "-c", 'approval_policy="never"',
               "-m", spec["model"], "-c", f"model_reasoning_effort={spec['model_reasoning_effort']}",
               "-s", spec["sandbox_mode"], "-C", project, "--json", "-o", last, "-"]
    env = {k: v for k, v in os.environ.items()
           if k not in ("TMUX", "TMUX_PANE", "SAY_BUSY_DIR", "SAY_REPORT_DIR", "SAY_QUEUE_DIR", "CLAUDECODE")}
    env.update(CODEX_HOME=home, TEAM_WORKER=args.worker,
               PATH=os.path.join(ROOT, "bin", "guard") + os.pathsep + env.get("PATH", ""))

    before = dirty(project)
    started = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
    with open(log, "w", encoding="utf-8") as out:
        code = subprocess.run(command, input=prompt, text=True, stdout=out, env=env, cwd=project).returncode
    after = dirty(project)
    changed = sorted(p for p in set(before) | set(after) if before.get(p) != after.get(p))
    record = {"time": started, "task": args.task, "worker": args.worker, "model": spec["model"],
              "effort": spec["model_reasoning_effort"], "sandbox": spec["sandbox_mode"], "exit": code,
              "thread_id": thread_id(log), "changed": changed, "log": log, "last_message": last}
    with open(os.path.join(common, "team-workers", args.task + ".jsonl"), "a", encoding="utf-8") as handle:
        handle.write(json.dumps(record, ensure_ascii=False) + "\n")

    print(f"{args.worker}: exit {code}, model {spec['model']}, thread {record['thread_id'] or '-'}")
    print("changed: " + (", ".join(changed) or "none"))
    print(f"log: {log}")
    try:
        with open(last, encoding="utf-8") as handle:
            print("---\n" + handle.read().strip())
    except OSError:
        print(f"마지막 응답 없음: {last}")
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
