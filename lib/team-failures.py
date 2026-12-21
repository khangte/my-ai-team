"""프로젝트와 세션에 속한 전송 실패를 기록하고 조회한다.

재제출 표식은 실패 기록 옆 retried/<실패 ID> 파일이다. O_EXCL로 만들어 같은 실패가 두 번 재제출되지 않는다.
예전 항목에는 message_id·reason·attempts가 없을 수 있다(그때는 모두 재시도 소진 실패였다).
"""

import datetime
import json
import os
import sys
import uuid


action, path, project, session, *args = sys.argv[1:]
retried_dir = os.path.join(os.path.dirname(path), "retried")


def retried_to(failure_id):
    """재제출됐으면 새 요청 ID, 아니면 None."""
    try:
        with open(os.path.join(retried_dir, failure_id), encoding="utf-8") as mark:
            return mark.read().strip() or "?"
    except FileNotFoundError:
        return None


if action == "record":
    if len(args) != 5:
        sys.exit("usage: record <path> <project> <session> <role> <message> <message_id> <reason> <attempts>")
    role, message, message_id, reason, attempts = args
    entry = {
        "id": uuid.uuid4().hex[:16],
        "project": project,
        "session": session,
        "role": role,
        "message": message,
        "message_id": message_id,
        "reason": reason,
        "attempts": int(attempts),
        "time": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
    }
    data = (json.dumps(entry, ensure_ascii=False) + "\n").encode()
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    try:
        os.write(fd, data)
    finally:
        os.close(fd)
    print(entry["id"])
    sys.exit(0)

if action == "claim":
    failure_id, new_id = args
    os.makedirs(retried_dir, mode=0o700, exist_ok=True)
    try:
        fd = os.open(os.path.join(retried_dir, failure_id), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    except FileExistsError:
        print(retried_to(failure_id), file=sys.stderr)
        sys.exit(3)
    with os.fdopen(fd, "w") as mark:
        mark.write(new_id + "\n")
    sys.exit(0)

if action == "unclaim":
    try:
        os.remove(os.path.join(retried_dir, args[0]))
    except FileNotFoundError:
        pass
    sys.exit(0)

entries = []
try:
    with open(path, encoding="utf-8") as journal:
        for line in journal:
            try:
                entry = json.loads(line)
            except json.JSONDecodeError:
                continue
            if entry["project"] == project and entry["session"] == session:
                entries.append(entry)
except FileNotFoundError:
    pass

if action == "summary":
    # 아직 재제출하지 않은 실패만 센다.
    summary = {}
    for entry in entries:
        if retried_to(entry["id"]):
            continue
        role = entry["role"]
        count, latest = summary.get(role, (0, ""))
        summary[role] = count + 1, max(latest, entry["time"])
    for role, (count, latest) in summary.items():
        print(f"{role}\t{count}\t{latest}")
elif action == "list":
    if not entries:
        print("기록된 전송 실패가 없습니다.")
    for entry in entries:
        message = json.dumps(entry["message"], ensure_ascii=False)
        status = entry.get("reason", "retries_exhausted")
        new_id = retried_to(entry["id"])
        if new_id:
            status += f" · 재제출됨 → {new_id}"
        print(f'{entry["id"]} · {entry["role"]} · {entry["time"]} · {status} · {message}')
elif action == "get":
    for entry in entries:
        if entry["id"] == args[0]:
            # 셋째 줄 이후가 본문이다. message_id가 없는 예전 항목은 "-"다.
            print(entry["role"], entry.get("message_id", "-"), entry["message"], sep="\n")
            break
    else:
        sys.exit("이 프로젝트와 세션에 해당하는 실패 ID가 없습니다.")
