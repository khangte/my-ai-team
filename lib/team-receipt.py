"""say 제출 기록(.pending), UserPromptSubmit 훅의 수신 확인(.received), 메시지별 이벤트 원장을 관리한다.

사용법:
  submit  <busy_dir> <state_key> <id> <from> <to> <gen> [kind]   stdin = 본문
  confirm <busy_dir> <state_key>                                  stdin = 훅 JSON
  event   <busy_dir> <id> <event> [키=값...]                      원장에 이벤트 한 줄을 덧붙인다
  unsubmit <busy_dir> <state_key> <id>                            되돌린 제출 한 건을 .pending에서 지운다
  finish  <busy_dir> <state_key> [파인 세대]                      Stop 훅. 이번 턴의 요청을 종료로 기록한다
  received <busy_dir> <id>                                        그 요청이 수신된 적 있으면 exit 0
  tasks   <busy_dir> <task|->                                     Task별 인계 수, 경과 시간, 지적 ID별 재작업을 출력한다

원장은 <busy_dir>/events.jsonl이다. 이벤트는 queued, submitted, received, finished, failed이며 retry_of로 원래 요청을 잇는다.
finish는 이번 턴이 받은 요청이 참고 알림(kind=note)이면 exit 0이다. Stop 훅은 그때 미보고 신호를 보내지 않는다.
훅에서 실행되므로 stdout에는 아무것도 쓰지 않는다(Claude는 컨텍스트에 붙이고 Codex는 실패로 표시한다).
본문은 남기지 않고 공백을 정규화한 sha256만 남긴다. 입력창 줄바꿈과 연속 공백 차이를 같은 본문으로 본다.
"""

import datetime
import fcntl
import hashlib
import json
import os
import re
import sys
import time


def digest(text):
    """공백을 정규화한 본문의 sha256 hex."""
    return hashlib.sha256(" ".join(text.split()).encode()).hexdigest()


def append_event(busy_dir, msg_id, event, **fields):
    """원장에 한 줄을 원자적으로 덧붙인다(O_APPEND 한 번의 write)."""
    entry = {"id": msg_id, "event": event,
             "time": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"), **fields}
    os.makedirs(busy_dir, mode=0o700, exist_ok=True)
    fd = os.open(os.path.join(busy_dir, "events.jsonl"), os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    try:
        os.write(fd, (json.dumps(entry, ensure_ascii=False) + "\n").encode())
    finally:
        os.close(fd)


def read_ledger(busy_dir):
    try:
        with open(os.path.join(busy_dir, "events.jsonl"), encoding="utf-8") as ledger:
            return [json.loads(line) for line in ledger if line.strip()]
    except (FileNotFoundError, json.JSONDecodeError):
        return []


def write_atomic(path, line):
    tmp = f"{path}.{os.getpid()}.tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as out:
        out.write(line)
    os.replace(tmp, path)


action, busy_dir, key, *args = sys.argv[1:]
pending = os.path.join(busy_dir, key + ".pending")
turn = os.path.join(busy_dir, key + ".turn")

def pending_lines():
    try:
        with open(pending, encoding="utf-8") as record:
            return [line for line in record if line.strip()]
    except FileNotFoundError:
        return []


def save_pending(lines):
    if lines:
        write_atomic(pending, "".join(lines[-PENDING_KEEP:]))
    else:
        try:
            os.remove(pending)
        except FileNotFoundError:
            pass


def locked():
    """.pending 갱신을 직렬화한다. 즉시 전송(SAY_NOWAIT)이 겹쳐도 서로의 제출 기록을 지우지 않는다."""
    os.makedirs(busy_dir, mode=0o700, exist_ok=True)
    handle = open(pending + ".lock", "a")
    fcntl.flock(handle, fcntl.LOCK_EX)
    return handle


# 미확인 제출을 줄 단위로 보관한다. 새 제출이 이전 미확인 제출을 덮어써 늦은 수신 확인을 놓치지 않게 한다.
PENDING_KEEP = 20

if action == "submit":
    msg_id, sender, to, gen, *rest = args
    kind = rest[0] if rest else "-"
    body = sys.stdin.buffer.read().decode("utf-8", "replace")
    with locked():
        save_pending(pending_lines() + [f"{msg_id} {sender} {to} {gen} {digest(body)} {int(time.time())} {kind}\n"])
elif action == "unsubmit":
    # 입력창 잔류나 전송 오류로 되돌린 제출만 지운다. 다른 요청의 미확인 기록은 남긴다.
    with locked():
        save_pending([line for line in pending_lines() if line.split()[0] != args[0]])
elif action == "confirm":
    # 기록 없음, 본문 불일치, JSON 오류는 모두 무시한다. 훅이 턴을 막지 않도록 항상 exit 0이다.
    try:
        # 이번 턴이 say 요청이 아니면 이전 턴의 요청이 이 턴의 종료로 기록되지 않게 먼저 지운다.
        try:
            os.remove(turn)
        except FileNotFoundError:
            pass
        prompt = json.load(sys.stdin.buffer)["prompt"]
        with locked():
            lines = pending_lines()
            # 같은 본문이 여럿이면 가장 최근 제출로 본다.
            match = next((line for line in reversed(lines) if line.split()[4] == digest(prompt)), None)
            if match is not None:
                lines.remove(match)
                save_pending(lines)
                write_atomic(os.path.join(busy_dir, key + ".received"), match)
        if match is not None:
            fields = match.split()
            kind = fields[6] if len(fields) > 6 else "-"
            write_atomic(turn, f"{fields[0]} {kind} {fields[3]}\n")
            append_event(busy_dir, fields[0], "received", kind=kind)
    except Exception:
        pass
    sys.exit(0)
elif action == "event":
    # key 자리는 요청 ID다.
    event, *pairs = args
    fields = dict(p.split("=", 1) for p in pairs if "=" in p and not p.endswith("="))
    # 큐에서 따로 흘린 제출(watcher, Stop drain)은 재제출 환경 변수가 없다. 재제출일 때만 요청별 표식을 남기고 그 표식으로 잇는다.
    lineage = os.path.join(busy_dir, "retry", key)
    if fields.get("retry_of"):
        os.makedirs(os.path.dirname(lineage), mode=0o700, exist_ok=True)
        write_atomic(lineage, fields["retry_of"] + "\n")
    else:
        try:
            with open(lineage, encoding="utf-8") as mark:
                fields["retry_of"] = mark.read().strip()
        except FileNotFoundError:
            pass
    append_event(busy_dir, key, event, **fields)
elif action == "finish":
    # args[0]은 Stop 훅을 만든 파인 세대다. 교체 전 파인의 늦은 Stop이 새 파인의 턴을 종료로 기록하지 않게 한다.
    hook_gen = args[0] if args and args[0] else "-"
    try:
        with open(turn, encoding="utf-8") as record:
            msg_id, kind, *rest = record.read().split()
        turn_gen = rest[0] if rest else "-"
        if "-" not in (hook_gen, turn_gen) and hook_gen != turn_gen:
            sys.exit(1)
        os.remove(turn)
    except (FileNotFoundError, ValueError):
        sys.exit(1)
    try:
        append_event(busy_dir, msg_id, "finished", kind=kind)
    except OSError:
        pass
    sys.exit(0 if kind == "note" else 1)
elif action == "tasks":
    # key 자리는 출력할 Task ID(전체는 -)다. 큐 적재(없으면 제출) 기준으로 메시지를 센다.
    tasks = {}
    seen = set()
    try:
        with open(os.path.join(busy_dir, "events.jsonl"), encoding="utf-8") as ledger:
            entries = [json.loads(line) for line in ledger if line.strip()]
    except FileNotFoundError:
        entries = []
    for entry in entries:
        task = entry.get("task")
        if not task or entry.get("event") not in ("queued", "submitted") or (key != "-" and task != key):
            continue
        if entry["id"] in seen:
            continue
        seen.add(entry["id"])
        item = tasks.setdefault(task, {"first": entry["time"], "last": entry["time"], "count": 0, "results": {}, "findings": {}})
        item["last"] = entry["time"]
        item["count"] += 1
        result = entry.get("result", "-")
        item["results"][result] = item["results"].get(result, 0) + 1
        # 교착 기준은 같은 지적과 같은 작성자 단위다. 같은 ID라도 작성자가 다르면 따로 센다.
        # 하이브리드는 한 파인(team-lead)이 여러 자식의 결과를 통합하므로 owner(자식) 표시가 있으면 그 자식을 작성자로 본다.
        author = entry.get("to", "-") if result == "changes-requested" else entry.get("from", "-")
        # owner는 "F1=자식,F2=자식" 또는 자식 하나다. 지적 ID가 아닌 키(경로 등)와 여러 자식의 나열은 지적별 작성자로 쓰지 않는다.
        parts = [o for o in entry.get("owner", "").split(",") if o]
        owners = {k: v for k, _, v in (o.partition("=") for o in parts) if re.fullmatch(r"F[0-9]+", k) and v}
        bare = [o for o in parts if "=" not in o]
        if len(bare) == 1:
            owners["*"] = bare[0]
        for finding in filter(None, entry.get("findings", "").split(",")):
            owner = owners.get(finding) or owners.get("*") or author
            counts = item["findings"].setdefault(finding, {}).setdefault(owner, {})
            counts[result] = counts.get(result, 0) + 1
    for task, item in tasks.items():
        span = (datetime.datetime.fromisoformat(item["last"]) - datetime.datetime.fromisoformat(item["first"])).total_seconds()
        results = ", ".join(f"{k} {v}" for k, v in item["results"].items())
        print(f"Task {task}: 메시지 {item['count']}건, 첫 인계 {item['first']}, 최근 {item['last']}, 경과 {int(span)}초, {results}")
        for finding, authors in item["findings"].items():
            line = lambda c: f"수정요청 {c.get('changes-requested', 0)}회, 수정 {c.get('fixed', 0)}회"
            mark = lambda c: " (교착 기준 도달)" if c.get("changes-requested", 0) >= 2 else ""
            total = {r: sum(c.get(r, 0) for c in authors.values()) for r in ("changes-requested", "fixed")}
            if len(authors) == 1:
                print(f"  {finding}: {line(total)}{mark(total)}")
                continue
            print(f"  {finding}: {line(total)}")
            for author, counts in authors.items():
                print(f"    {author}: {line(counts)}{mark(counts)}")
    sys.exit(0)
elif action == "received":
    try:
        with open(os.path.join(busy_dir, "events.jsonl"), encoding="utf-8") as ledger:
            for line in ledger:
                try:
                    entry = json.loads(line)
                except json.JSONDecodeError:
                    continue
                if entry.get("id") == key and entry.get("event") == "received":
                    sys.exit(0)
    except FileNotFoundError:
        pass
    sys.exit(1)
else:
    sys.exit(f"알 수 없는 action: {action}")
