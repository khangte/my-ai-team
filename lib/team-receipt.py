"""say 제출 기록(.pending)과 UserPromptSubmit 훅의 수신 확인(.received)을 관리한다.

사용법:
  submit <busy_dir> <state_key> <id> <from> <to> <gen>   stdin = 본문
  confirm <busy_dir> <state_key>                         stdin = 훅 JSON

훅에서 실행되므로 stdout에는 아무것도 쓰지 않는다(Claude는 컨텍스트에 붙이고 Codex는 실패로 표시한다).
본문은 남기지 않고 공백을 정규화한 sha256만 남긴다. 입력창 줄바꿈·연속 공백 차이를 같은 본문으로 본다.
"""

import hashlib
import json
import os
import sys
import time


def digest(text):
    """공백을 정규화한 본문의 sha256 hex."""
    return hashlib.sha256(" ".join(text.split()).encode()).hexdigest()


action, busy_dir, key, *args = sys.argv[1:]
pending = os.path.join(busy_dir, key + ".pending")

if action == "submit":
    # shortcut: 새 제출이 이전 미확인 기록을 덮어쓴다 — 요청별 이력이 필요해지면 append 원장으로 바꾼다
    msg_id, sender, to, gen = args
    body = sys.stdin.buffer.read().decode("utf-8", "replace")
    line = f"{msg_id} {sender} {to} {gen} {digest(body)} {int(time.time())}\n"
    os.makedirs(busy_dir, mode=0o700, exist_ok=True)
    tmp = f"{pending}.{os.getpid()}.tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as out:
        out.write(line)
    os.replace(tmp, pending)
elif action == "confirm":
    # 기록 없음·본문 불일치·JSON 오류는 모두 무시한다. 훅이 턴을 막지 않도록 항상 exit 0이다.
    try:
        prompt = json.load(sys.stdin.buffer)["prompt"]
        with open(pending, encoding="utf-8") as record:
            fields = record.read().split()
        if fields[4] == digest(prompt):
            os.replace(pending, os.path.join(busy_dir, key + ".received"))
    except Exception:
        pass
    sys.exit(0)
else:
    sys.exit(f"알 수 없는 action: {action}")
