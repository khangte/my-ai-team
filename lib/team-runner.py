"""격리 실행기(선택 사용 파일럿): 고정한 변경본에서 정해진 검사 명령을 모델 호출 없이 실행하고 구조화된 이벤트로 남긴다.

사용법 (저장소 안에서 실행, 경로는 저장소 루트 기준):
  run    --task T --stage S [--budget N] [--base REV] [--path P]... -- 명령 [인자...]
  status --task T

run은 현재 변경본의 식별자(snapshot id와 같다)를 계산하고, 기준 커밋의 임시 worktree에 그 내용을 옮겨 명령을 실행한다.
실행 중 작업 디렉터리가 바뀌어도 결과는 고정한 변경본에 묶인다. 출력은 로그 파일로 남기고, 실패할 때만 마지막 40줄을 보여 준다.
이벤트는 git 공용 디렉터리의 team-runs/<task>.jsonl에 남긴다.
  task는 작업 전체, revision은 고정 변경본, attempt는 그 변경본과 단계의 실행 회차다.
  종료 이벤트(attempt.finished)는 task, revision, attempt, stage가 같으면 한 번만 반영한다.
  --budget은 작업 전체의 실행 예산이다. team-runs/<task>.budget에 저장해 이후 호출에도 적용하고, 변경본이 바뀌어도 차감한다.
  넘으면 실행하지 않고 attempt 0의 held(task_budget_exhausted)로 남긴다.
  절대 경로이거나 트리 밖으로 나가는 심볼릭 링크(기준 커밋에 추적된 링크 포함)가 있으면 실행하지 않고 held로 남긴다.
종료 코드: 0 passed, 1 failed, 3 held, 2 사용법 오류.
tmux 파인과 역할 구성은 바꾸지 않는다. 독립 리뷰어가 요구 명령을 직접 실행하는 절차도 그대로다.
"""

import argparse
import datetime
import fcntl
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile

# 저장소 lib/에 __pycache__를 남기지 않는다.
sys.dont_write_bytecode = True
_spec = importlib.util.spec_from_file_location(
    "team_snapshot", os.path.join(os.path.dirname(os.path.abspath(__file__)), "team-snapshot.py"))
snapshot = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(snapshot)


def runs_path(task):
    approvals = snapshot.ledger(task)  # Task ID 검증과 공용 디렉터리 계산을 재사용한다
    return os.path.join(os.path.dirname(os.path.dirname(approvals)), "team-runs", task + ".jsonl")


def read_events(path):
    try:
        with open(path, encoding="utf-8") as handle:
            return [json.loads(line) for line in handle if line.strip()]
    except FileNotFoundError:
        return []


def now():
    return datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")


class Ledger:
    """작업별 이벤트 원장. flock으로 attempt 번호 할당과 종료 반영을 직렬화한다."""

    def __init__(self, task):
        self.path = runs_path(task)
        os.makedirs(os.path.dirname(self.path), mode=0o700, exist_ok=True)
        self.lock = open(self.path + ".lock", "a")

    def __enter__(self):
        fcntl.flock(self.lock, fcntl.LOCK_EX)
        return self

    def __exit__(self, *exc):
        fcntl.flock(self.lock, fcntl.LOCK_UN)

    def events(self):
        return read_events(self.path)

    def append(self, entry):
        key = (entry["task"], entry["revision"], entry["attempt"], entry["stage"], entry["event"])
        if entry["event"] == "attempt.finished" and any(
                (e["task"], e["revision"], e["attempt"], e["stage"], e["event"]) == key for e in self.events()):
            return False
        with open(self.path, "a", encoding="utf-8") as out:
            out.write(json.dumps(entry, ensure_ascii=False) + "\n")
        return True


def unsafe_link(tree, rel, link_target):
    """절대 경로이거나 트리 밖으로 나가는 링크면 True. 명령이 링크를 따라 실제 작업 디렉터리를 바꾸지 못하게 한다."""
    if os.path.isabs(link_target):
        return True
    resolved = os.path.normpath(os.path.join(os.path.dirname(rel), link_target))
    return resolved == ".." or resolved.startswith(".." + os.sep)


def materialize(base, files, target):
    """기준 커밋의 worktree를 만들고 고정한 경로별 내용을 그대로 옮긴다."""
    snapshot.git("worktree", "add", "--detach", "--quiet", target, base)
    # 기준 커밋에 추적된 링크도 검사한다.
    for folder, dirs, names in os.walk(target):
        dirs[:] = [d for d in dirs if d != ".git"]
        for name in dirs + names:
            full = os.path.join(folder, name)
            if os.path.islink(full) and unsafe_link(target, os.path.relpath(full, target), os.readlink(full)):
                raise RuntimeError(f"unsafe_symlink {os.path.relpath(full, target)}")
    for path, entry in files.items():
        dest = os.path.join(target, path)
        if os.path.lexists(dest):
            os.remove(dest)
        if entry is None:
            continue
        os.makedirs(os.path.dirname(dest) or ".", exist_ok=True)
        if os.path.islink(path):
            if unsafe_link(target, path, os.readlink(path)):
                raise RuntimeError(f"unsafe_symlink {path}")
            os.symlink(os.readlink(path), dest)
        else:
            shutil.copy2(path, dest)


TAIL_BYTES = 64 * 1024
TAIL_LINES = 40


def tail(path):
    """로그 끝의 최대 64KiB에서 마지막 40줄만 읽는다. 큰 출력을 통째로 메모리에 올리지 않는다."""
    with open(path, "rb") as log:
        log.seek(0, os.SEEK_END)
        size = log.tell()
        log.seek(max(0, size - TAIL_BYTES))
        data = log.read()
    lines = data.decode("utf-8", "replace").splitlines()
    if size > TAIL_BYTES:
        lines = lines[1:]  # 잘린 첫 줄은 버린다
    return "\n".join(lines[-TAIL_LINES:]) + "\n"


def budget_file(ledger_path):
    return ledger_path[:-len(".jsonl")] + ".budget"


def run(args):
    snapshot.check_name(args.stage, "단계")
    base = snapshot.resolve_base(args.base)
    scope = "explicit" if args.path else "all"
    paths = snapshot.to_root(args.path) or snapshot.changed_paths(base)
    revision, files = snapshot.revision(base, paths)
    root = os.getcwd()
    with Ledger(args.task) as ledger:
        events = ledger.events()
        started = [e for e in events if e["event"] == "attempt.started"]
        attempt = 1 + sum(1 for e in started if e["revision"] == revision and e["stage"] == args.stage)
        common = {"task": args.task, "revision": revision, "attempt": attempt, "stage": args.stage}
        # 예산은 작업 단위로 저장해 --budget 없이 실행한 다음 호출에도 적용한다. 새 값을 주면 바꾼다.
        if args.budget is not None:
            budget_tmp = budget_file(ledger.path) + ".tmp"
            with open(budget_tmp, "w") as out:
                out.write(f"{args.budget}\n")
            os.replace(budget_tmp, budget_file(ledger.path))
        try:
            with open(budget_file(ledger.path)) as handle:
                budget = int(handle.read().strip())
        except (FileNotFoundError, ValueError):
            budget = None
        if budget is not None and len(started) >= budget:
            # 실행하지 않은 보류는 attempt 0으로 남겨 이후 실제 회차의 종료 이벤트와 겹치지 않게 한다.
            ledger.append({**common, "attempt": 0, "event": "attempt.finished", "status": "held",
                           "reason": "task_budget_exhausted", "time": now()})
            print(f"held {args.task} {args.stage}: 작업 예산 {budget}회를 모두 썼다. 남은 지적과 검증 결과를 team-lead에 전달한다")
            return 3
        ledger.append({**common, "event": "attempt.started", "command": args.command, "base": base,
                       "scope": scope, "files": sorted(files), "time": now()})
    log_dir = os.path.join(os.path.dirname(ledger.path), args.task)
    os.makedirs(log_dir, mode=0o700, exist_ok=True)
    log_path = os.path.join(log_dir, f"{args.stage}-{revision[7:19]}-{attempt}.log")
    work = tempfile.mkdtemp(prefix="team-run-")
    tree = os.path.join(work, "tree")
    code, status, reason = None, "held", None
    # 시작한 attempt는 어떤 오류로 끝나도 종료 이벤트를 남긴다. 실제 작업 디렉터리는 읽기만 한다.
    try:
        materialize(base, files, tree)
        os.chdir(tree)
        copied = snapshot.revision(base, paths)[0]
        os.chdir(root)
        if copied != revision:
            reason = "revision_changed_during_copy"
        else:
            with open(log_path, "wb") as log:
                try:
                    code = subprocess.run(args.command, cwd=tree, stdout=log, stderr=subprocess.STDOUT).returncode
                except OSError as error:
                    log.write(f"실행 실패: {error}\n".encode())
                    code = 127
            status = "passed" if code == 0 else "failed"
    except BaseException as error:
        reason = f"runner_error: {type(error).__name__}: {error}"[:300]
        # git 오류는 snapshot.git이 SystemExit으로 알린다. 그 밖의 중단(Ctrl+C)은 기록 뒤 그대로 올린다.
        if not isinstance(error, (Exception, SystemExit)):
            raise
    finally:
        os.chdir(root)
        if status == "held" and reason is None:
            reason = "interrupted"
        entry = {**common, "event": "attempt.finished", "status": status, "exit": code, "output": log_path, "time": now()}
        if reason:
            entry["reason"] = reason
        with Ledger(args.task) as ledger:
            ledger.append(entry)
        subprocess.run(["git", "worktree", "remove", "--force", tree], capture_output=True)
        subprocess.run(["git", "worktree", "prune"], capture_output=True)
        shutil.rmtree(work, ignore_errors=True)
    print(f"{status} {args.task} {args.stage} attempt {attempt} {revision} exit={code} log={log_path}"
          + (f" reason={reason}" if reason else ""))
    if status == "failed":
        # 모델에는 실패한 항목만 넘긴다. 통과한 출력은 로그 경로로만 남긴다.
        sys.stdout.write(tail(log_path))
    return {"passed": 0, "failed": 1}.get(status, 3)


def status(args):
    snapshot.to_root([])
    events = read_events(runs_path(args.task))
    latest = {}
    for e in events:
        if e["event"] == "attempt.finished":
            latest[e["stage"]] = e
    if not latest:
        print(f"{args.task}: 실행 기록 없음")
        return 0
    used = sum(1 for e in events if e["event"] == "attempt.started")
    print(f"{args.task}: 실행 {used}회")
    for stage, e in latest.items():
        # 실행 때 경로 집합으로 지금 내용을 다시 계산해 낡은 결과를 표시한다.
        started = next((x for x in events if x["event"] == "attempt.started" and x["revision"] == e["revision"]), None)
        stale = ""
        if started is not None:
            # 경로를 생략한 실행은 지금의 전체 변경 경로로 다시 계산한다. 새 파일이 생겨도 낡음으로 드러난다.
            paths = started["files"] if started.get("scope") == "explicit" else snapshot.changed_paths(started["base"])
            if snapshot.revision(started["base"], paths)[0] != e["revision"]:
                stale = ", 현재 변경본과 다름"
        print(f"  {stage}: {e['status']}, attempt {e['attempt']}, {e['revision'][:19]}{stale}"
              + (f", {e['reason']}" if e.get("reason") else ""))
    return 0


def main(argv):
    parser = argparse.ArgumentParser(prog="runner")
    sub = parser.add_subparsers(dest="action", required=True)
    p_run = sub.add_parser("run")
    p_run.add_argument("--task", required=True)
    p_run.add_argument("--stage", required=True)
    p_run.add_argument("--budget", type=int)
    p_run.add_argument("--base", default="HEAD")
    p_run.add_argument("--path", action="append", default=[])
    p_run.add_argument("command", nargs=argparse.REMAINDER)
    p_st = sub.add_parser("status")
    p_st.add_argument("--task", required=True)
    args = parser.parse_args(argv)
    if args.action == "run":
        if args.command[:1] == ["--"]:
            args.command = args.command[1:]
        if not args.command:
            parser.error("실행할 명령이 없다")
        return run(args)
    return status(args)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
