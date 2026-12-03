#!/usr/bin/env python3
"""혼합 팀 기준선 계측: 허용 필드만 JSONL로 기록하고 공급자 훅을 같은 사건 형태로 투영한다.

사용법:
    team-baseline.py record RUN_DIR EVENT key=value...
    team-baseline.py hook RUN_DIR ROLE PROVIDER PANE_ID   (stdin: 공급자 훅 JSON)
    team-baseline.py verify RUN_DIR PROJECT SOCKET SESSION STATE_DIR... ROLE:PROVIDER...
    team-baseline.py summarize RUN_DIR   (stdout: 메타데이터만 담은 Markdown 요약)

RUN_DIR은 현재 사용자 소유·0700 디렉터리이고 소유자 전용 run.json(실행 명세)을 담는다.
프롬프트·답변·툴 입출력·오류 원문은 어떤 경로로도 기록하거나 출력하지 않는다.
record 실패는 값 없는 고정 오류 코드로 알리고, hook 실패는 출력 없이 미관측으로 끝낸다.
"""
import json
import math
import os
import re
import stat
import statistics
import sys
import time
import uuid

VERSION = 1
EVENTS = {
    "setup_started", "preflight_finished", "pane_ready", "hook_seen", "task_started", "task_finished",
    "send_requested", "enqueued", "attempt_started", "submit_ok", "attempt_failed", "delivery_failed",
    "turn_started", "turn_stopped", "turn_interrupted", "usage", "manual_recovery",
}
# outcome은 아래 사건에만 허용하고 사건별 고정 상태값만 받는다.
OUTCOMES = {
    "preflight_finished": {"ok", "failed"},
    "pane_ready": {"ok", "failed"},
    "task_finished": {"approved", "approval_unverified", "collected", "failed", "timed_out"},
    "attempt_failed": {"send_error", "input_stuck"},
    "delivery_failed": {"immediate", "retries_exhausted"},
}
FIELDS = (
    "task_id", "message_id", "attempt_id", "from_role", "to_role", "role", "provider", "pane_id",
    "session_id", "turn_id", "outcome", "receiver_state", "case_type", "warmth", "model", "usage_scope",
    "usage_id", "input_tokens", "cache_read_tokens", "cache_write_tokens", "output_tokens",
)
USAGE_FIELDS = {"model", "usage_scope", "usage_id", "input_tokens", "cache_read_tokens", "cache_write_tokens", "output_tokens"}
TOKEN_FIELDS = {"input_tokens", "cache_read_tokens", "cache_write_tokens", "output_tokens"}
PROVIDERS = {"claude", "codex"}
ENUMS = {
    "provider": PROVIDERS,
    "receiver_state": {"idle", "busy", "unknown"},
    "case_type": {"small_change", "read_only", "design_review"},
    "warmth": {"cold", "warm", "unknown"},
    "usage_scope": {"attempt", "session_cumulative"},
}
HEX_ID = re.compile(r"[0-9a-f]{32}")
# 공급자 세션·턴·사용량 ID: 공백·경로 문자가 없는 짧은 식별자만 받는다.
OPAQUE_ID = re.compile(r"[0-9A-Za-z][0-9A-Za-z_-]{7,63}")
PANE_ID = re.compile(r"\$[0-9]+:%[0-9]+")
MODEL = re.compile(r"[A-Za-z0-9][A-Za-z0-9._:/@\[\]-]{0,63}")
TOKEN = re.compile(r"[0-9]{1,15}")
# say가 표본 메시지 맨 앞에 붙이는 식별 접두사. 두 ID 외에는 읽지 않는다.
MARKER = re.compile(r"\s*\[baseline:([0-9a-f]{32}):([0-9a-f]{32})\]")
HOOK_EVENTS = {
    "SessionStart": "hook_seen",
    "UserPromptSubmit": "turn_started",
    "Stop": "turn_stopped",
    "StopFailure": "turn_interrupted",  # Claude: API 오류로 끝난 턴
    "Interrupt": "turn_interrupted",  # Codex: 사용자가 중단한 턴
    "PostModelRequest": "usage",  # Codex: 모델 요청 시도 하나의 토큰(실패·취소 시도 포함)
}
# Codex token_usage 필드 → 기록 필드. 0.172.0 실페이로드에서 확인한 이름이다. 없는 필드는 null(미확인)로 남긴다.
CODEX_TOKENS = (("input_tokens", "input_tokens"), ("cached_input_tokens", "cache_read_tokens"),
                ("cache_write_input_tokens", "cache_write_tokens"), ("output_tokens", "output_tokens"))
RECORD_KEYS = {"version", "event", "event_id", "mono_ns", *FIELDS}
STOP_EVENTS = ("turn_stopped", "turn_interrupted")
KIND_LABELS = {"synthetic": "합성", "live": "실모델"}
UNKNOWN = "미확인"


class Fail(Exception):
    """값을 담지 않는 고정 오류 코드."""


def check_private(st, mode):
    """현재 사용자 소유이고 그룹·기타 권한이 없는지 확인한다."""
    if st.st_uid != os.geteuid() or stat.S_IMODE(st.st_mode) & 0o077 or (mode and stat.S_IMODE(st.st_mode) != mode):
        raise Fail("EPERM")


def load_run(run_dir):
    """실행 디렉터리와 명세를 검증하고 명세를 돌려준다."""
    try:
        st = os.lstat(run_dir)
    except OSError:
        raise Fail("ERUN") from None
    if not stat.S_ISDIR(st.st_mode):
        raise Fail("ERUN")
    check_private(st, 0o700)
    try:
        fd = os.open(os.path.join(run_dir, "run.json"), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        raise Fail("ESPEC") from None
    with os.fdopen(fd, encoding="utf-8") as f:
        fst = os.fstat(f.fileno())
        if not stat.S_ISREG(fst.st_mode):
            raise Fail("ESPEC")
        check_private(fst, 0)
        try:
            spec = json.load(f)
        except (ValueError, UnicodeDecodeError):
            raise Fail("ESPEC") from None
    if not isinstance(spec, dict) or spec.get("kind") not in ("synthetic", "live"):
        raise Fail("ESPEC")
    roles = spec.get("roles")
    if not isinstance(roles, list) or not roles:
        raise Fail("ESPEC")
    providers = {}
    for entry in roles:
        if not isinstance(entry, dict) or entry.get("provider") not in PROVIDERS or not isinstance(entry.get("role"), str):
            raise Fail("ESPEC")
        if entry["role"] in providers:
            raise Fail("ESPEC")
        providers[entry["role"]] = entry["provider"]
    spec["_providers"] = providers
    return spec


def validate(spec, event, key, value):
    """필드 하나를 계약대로 변환한다. 'null'은 모름이다."""
    if value is None or value == "null":
        return None
    if key in ("task_id", "message_id", "attempt_id"):
        ok = HEX_ID.fullmatch(value)
    elif key in ("from_role", "to_role", "role"):
        ok = value in spec["_providers"]
    elif key in ENUMS:
        ok = value in ENUMS[key]
    elif key == "pane_id":
        ok = PANE_ID.fullmatch(value)
    elif key in ("session_id", "turn_id", "usage_id"):
        ok = OPAQUE_ID.fullmatch(value)
    elif key == "outcome":
        ok = value in OUTCOMES.get(event, ())
    elif key == "model":
        ok = MODEL.fullmatch(value)
    elif key in TOKEN_FIELDS:
        if not TOKEN.fullmatch(value):
            raise Fail("EFIELD")
        return int(value)
    else:
        ok = False
    if not ok:
        raise Fail("EFIELD")
    return value


def build(spec, event, fields):
    """사건 레코드를 만든다. 모든 스키마 필드를 담고 없는 값은 null이다."""
    if event not in EVENTS:
        raise Fail("EEVENT")
    record = {"version": VERSION, "event": event, "event_id": uuid.uuid4().hex, "mono_ns": time.monotonic_ns()}
    record.update(dict.fromkeys(FIELDS))
    for key, value in fields.items():
        # 사용량 필드는 usage 전용이고, 관측 모델만 hook_seen에도 허용한다.
        if key not in FIELDS or (key in USAGE_FIELDS and event != "usage" and (event, key) != ("hook_seen", "model")):
            raise Fail("EFIELD")
        record[key] = validate(spec, event, key, value)
    # 작업 사건은 작업 ID 없이 집계할 수 없다. 읽기도 build를 거치므로 기존의 잘못된 줄은 손상으로 센다.
    if event in ("task_started", "task_finished") and record["task_id"] is None:
        raise Fail("EFIELD")
    return record


def append(run_dir, record):
    """소유자 전용 이벤트 파일에 레코드 한 줄을 한 번의 write로 덧붙인다."""
    data = (json.dumps(record, separators=(",", ":")) + "\n").encode()
    try:
        fd = os.open(os.path.join(run_dir, "events.jsonl"), os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
    except OSError:
        raise Fail("EWRITE") from None
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise Fail("EWRITE")
        check_private(st, 0)
        if os.write(fd, data) != len(data):
            raise Fail("EWRITE")
    except OSError:
        raise Fail("EWRITE") from None
    finally:
        os.close(fd)


def cmd_record(args):
    """record RUN_DIR EVENT key=value..."""
    if len(args) < 2:
        raise Fail("EUSAGE")
    run_dir, event, *pairs = args
    spec = load_run(run_dir)
    fields = {}
    for pair in pairs:
        key, sep, value = pair.partition("=")
        if not sep or key in fields:
            raise Fail("EFIELD")
        fields[key] = value
    append(run_dir, build(spec, event, fields))


def cmd_hook(args):
    """hook RUN_DIR ROLE PROVIDER PANE_ID — 처리하지 않는 훅과 모든 실패는 조용히 무시한다."""
    if len(args) != 4:
        return
    run_dir, role, provider, pane_id = args
    try:
        data = json.loads(sys.stdin.buffer.read())
    except ValueError:
        return
    if not isinstance(data, dict) or data.get("hook_event_name") not in HOOK_EVENTS:
        return
    spec = load_run(run_dir)
    if spec["_providers"].get(role) != provider:
        return
    event = HOOK_EVENTS[data["hook_event_name"]]
    fields = {"role": role, "provider": provider, "pane_id": pane_id}
    for key in ("session_id", "turn_id"):
        value = data.get(key)
        # 형식이 맞지 않는 공급자 ID는 버리고 null로 남긴다.
        if isinstance(value, str) and OPAQUE_ID.fullmatch(value):
            fields[key] = value
    prompt = data.get("prompt")
    if event == "turn_started" and isinstance(prompt, str):
        marker = MARKER.match(prompt)
        if marker:
            fields["message_id"], fields["task_id"] = marker.groups()
    model = data.get("model")
    if event in ("hook_seen", "usage") and isinstance(model, str) and MODEL.fullmatch(model):
        fields["model"] = model
    if event == "usage":
        # 숫자가 없는 시도도 기록해 분모에 남긴다. 토큰 값은 음이 아닌 정수만 받는다.
        fields["usage_scope"] = "attempt"
        usage = data.get("token_usage")
        for src, dst in CODEX_TOKENS if isinstance(usage, dict) else ():
            value = usage.get(src)
            if type(value) is int and value >= 0:
                fields[dst] = str(value)
    append(run_dir, build(spec, event, fields))


def cmd_verify(args):
    """실험 격리 확인: 프로젝트·소켓·세션·역할이 명세와 같고 경로가 모두 실행 디렉터리 아래인지 본다."""
    if len(args) < 4:
        raise Fail("EUSAGE")
    run_dir, project, socket, session, *rest = args
    spec = load_run(run_dir)
    root = os.path.realpath(run_dir)

    def inside(path):
        real = os.path.realpath(path)
        return real != root and os.path.commonpath([root, real]) == root

    states = [arg for arg in rest if os.sep in arg]
    members = dict(arg.rsplit(":", 1) for arg in rest if os.sep not in arg and ":" in arg)
    if len(states) + len(members) != len(rest) or not states:
        raise Fail("EUSAGE")
    for key, actual in (("project", project), ("tmux_socket", socket)):
        if not isinstance(spec.get(key), str) or os.path.realpath(spec[key]) != os.path.realpath(actual) or not inside(actual):
            raise Fail("EISOLATION")
    if spec.get("session_name") != session or not all(map(inside, states)) or members != spec["_providers"]:
        raise Fail("EISOLATION")


def load_events(run_dir, spec):
    """이벤트 파일을 읽고 기록 계약으로 다시 검증한다. 맞지 않는 줄은 내용 없이 개수만 센다."""
    try:
        fd = os.open(os.path.join(run_dir, "events.jsonl"), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except FileNotFoundError:
        return [], 0, 0
    except OSError:
        raise Fail("EREAD") from None
    with os.fdopen(fd, "rb") as f:
        st = os.fstat(f.fileno())
        if not stat.S_ISREG(st.st_mode):
            raise Fail("EREAD")
        check_private(st, 0)
        lines = f.read().splitlines()
    events, seen, bad, dup = [], set(), 0, 0
    for line in lines:
        try:
            raw = json.loads(line)
            if not isinstance(raw, dict) or set(raw) != RECORD_KEYS or raw["version"] != VERSION:
                raise Fail("ERECORD")
            mono, event_id, event = raw["mono_ns"], raw["event_id"], raw["event"]
            if type(mono) is not int or mono < 0 or not isinstance(event_id, str) or not HEX_ID.fullmatch(event_id):
                raise Fail("ERECORD")
            if not isinstance(event, str):
                raise Fail("ERECORD")
            fields = {}
            for key in FIELDS:
                value = raw[key]
                if type(value) is int and key in TOKEN_FIELDS:
                    value = str(value)
                if value is not None and not isinstance(value, str):
                    raise Fail("ERECORD")
                if value is not None:
                    fields[key] = value
            record = build(spec, event, fields)
        except (ValueError, Fail):
            bad += 1
            continue
        if event_id in seen:
            dup += 1
            continue
        seen.add(event_id)
        record.update(event_id=event_id, mono_ns=mono)
        events.append(record)
    events.sort(key=lambda r: r["mono_ns"])  # 같은 시각은 파일 순서를 유지한다.
    return events, bad, dup


def match_turns(events):
    """턴 시작과 종료를 파인별로 연결한다. 애매한 종료는 연결하지 않고 열린 턴은 미연결로 남긴다.

    턴 ID가 있으면 같은 공급자 세션·턴 ID로만 연결한다. 턴 ID가 없으면 같은 세션에서 열린 턴이
    하나일 때만 연결한다. 턴 ID 없는 공급자(Claude)는 턴이 순차이므로 새 시작 전에 열려 있던 턴은
    종료 누락으로 닫는다. 공급자 세션이 바뀌면 그 파인의 열린 턴을 모두 미연결로 남긴다.
    """
    turns, opened, sessions = [], {}, {}
    for ev in events:
        name, pane, sid = ev["event"], ev["pane_id"], ev["session_id"]
        if name not in ("hook_seen", "turn_started", *STOP_EVENTS) or pane is None:
            continue
        live = opened.setdefault(pane, [])
        if sid and sessions.get(pane, sid) != sid:
            live.clear()
        if sid:
            sessions[pane] = sid
        if name == "turn_started":
            if ev["turn_id"] is None:
                live[:] = [t for t in live if t["start"]["turn_id"] is not None]
            turn = {"start": ev, "end": None, "state": "open"}
            turns.append(turn)
            live.append(turn)
        elif name in STOP_EVENTS:
            cand = [t for t in live if t["start"]["session_id"] == sid
                    and (ev["turn_id"] is None or t["start"]["turn_id"] == ev["turn_id"])]
            if len(cand) == 1:
                live.remove(cand[0])
                cand[0].update(end=ev, state="stopped" if name == "turn_stopped" else "interrupted")
    return turns


def idle_delay(events, send, recv):
    """수신자가 유휴가 된 뒤 수신까지의 시간. 유휴 시작을 확인할 수 없거나 기록되지 않은 턴이 의심되면 None."""
    pane = recv["pane_id"]
    if pane is None or pane != send["pane_id"]:
        return None
    if send["receiver_state"] == "idle":
        since = send["mono_ns"]
    elif send["receiver_state"] == "busy":
        stops = [e["mono_ns"] for e in events if e["event"] in STOP_EVENTS and e["pane_id"] == pane
                 and send["mono_ns"] <= e["mono_ns"] <= recv["mono_ns"]]
        if not stops:
            return None
        since = max(stops)
    else:
        return None
    if any(e["event"] == "turn_started" and e["pane_id"] == pane and since < e["mono_ns"] < recv["mono_ns"] for e in events):
        return None
    return recv["mono_ns"] - since


def deliveries(events, turns):
    """발신 요청(send_requested 한 건 = 분모 한 단위)마다 수신 상태와 지연을 구한다.

    요청 키는 task_id·message_id·예상 수신 역할이다. 요청 구간은 그 요청부터 같은 키의 다음 요청까지다.
    수신 턴과 최종 실패(delivery_failed)는 구간에 든 요청 하나에만 귀속한다. 후보가 둘 이상이거나 구간 경계와
    같은 시각이면 어느 요청에도 붙이지 않는다(그 요청은 다른 증거가 없으면 미확인). 요청보다 앞선 사건은 잇지 않는다.
    같은 키의 앞선 요청이 미해결인 채로 온 수신·오배달·최종 실패도 어느 요청 것인지 모호하므로 붙이지 않는다.
    큐 내부 재시도(attempt_*)는 요청을 늘리지 않고 시도 건수로만 센다.
    """
    sends = [e for e in events if e["event"] == "send_requested" and e["message_id"]]
    keyof = lambda e: (e["task_id"], e["message_id"], e["to_role"])
    window = {}
    for i, send in enumerate(sends):
        # 경계는 다음 요청 시각을 포함한다. 그 시각의 결과는 두 요청 모두 후보가 되어 모호해진다.
        window[i] = (send["mono_ns"], next((s["mono_ns"] for s in sends[i + 1:] if keyof(s) == keyof(send)), math.inf))
    inside = lambda i, ns: window[i][0] <= ns <= window[i][1]

    def owner(ns, match):
        """구간에 ns가 들고 match를 만족하는 요청이 정확히 하나면 그 번호, 아니면 None."""
        cand = [i for i, send in enumerate(sends) if match(send) and inside(i, ns)]
        return cand[0] if len(cand) == 1 else None

    got = {i: [] for i in range(len(sends))}
    wrong, failed = set(), set()
    # 같은 키의 앞선 요청이 미해결(수신·오배달·최종 실패 없음)이면 그 결과는 어느 요청 것인지 모호하다.
    pending_before = lambda i: any(keyof(sends[k]) == keyof(sends[i]) and not got[k]
                                   and k not in failed and k not in wrong for k in range(i))
    obs = [(e["mono_ns"], 0, e) for e in events if e["event"] == "delivery_failed" and e["message_id"]]
    obs += [(t["start"]["mono_ns"], 1, t) for t in turns if t["start"]["message_id"]]
    # 최종 결과는 시각 순으로 한 번씩 귀속해, 앞 결과로 해결된 요청이 뒤 결과의 모호성 판단에 반영되게 한다.
    for ns, kind, x in sorted(obs, key=lambda o: o[:2]):
        if kind == 0:
            # 예전 기록처럼 task_id·to_role이 빠졌으면 남은 필드와 구간으로 요청 하나가 정해질 때만 귀속한다.
            i = owner(ns, lambda s: s["message_id"] == x["message_id"]
                      and x["task_id"] in (None, s["task_id"]) and x["to_role"] in (None, s["to_role"]))
            if i is not None and not pending_before(i):
                failed.add(i)
            continue
        st = x["start"]
        same = lambda s: (s["task_id"], s["message_id"]) == (st["task_id"], st["message_id"])
        # 예상 역할 요청에 하나로 붙으면 수신, 아니면 같은 메시지의 요청 하나에 붙을 때만 오배달이다.
        i = owner(ns, lambda s: same(s) and s["to_role"] == st["role"])
        if i is not None:
            if not pending_before(i):
                got[i].append(x)
        elif not any(same(s) and s["to_role"] == st["role"] and inside(k, ns) for k, s in enumerate(sends)):
            k = owner(ns, same)
            if k is not None and not pending_before(k):
                wrong.add(k)
    result = []
    for i, send in enumerate(sends):
        right = got[i]
        if i in wrong:
            status = "오배달"
        elif len(right) > 1:
            status = "중복"
        elif right:
            status = "수신"
        else:
            status = "유실 확인" if i in failed else UNKNOWN
        item = {"send": send, "status": status, "total": None, "idle": None, "turn": None}
        if status in ("수신", "중복"):
            first = right[0]
            item["total"] = first["start"]["mono_ns"] - send["mono_ns"]
            item["idle"] = idle_delay(events, send, first["start"])
            if first["state"] == "stopped":
                item["turn"] = first["end"]["mono_ns"] - first["start"]["mono_ns"]
        result.append(item)
    return result


def fmt_ms(ns):
    return f"{ns / 1e6:.1f}".rstrip("0").rstrip(".") + "ms"


def stat_row(label, values, denom):
    """관측/분모, 중앙값, 최근접 순위 P95와 표본 수를 한 행으로 낸다."""
    if not values:
        return f"| {label} | 0/{denom} | {UNKNOWN} | {UNKNOWN} |"
    ordered = sorted(values)
    p95 = ordered[math.ceil(0.95 * len(ordered)) - 1]
    return f"| {label} | {len(ordered)}/{denom} | {fmt_ms(statistics.median(ordered))} | {fmt_ms(p95)} (n={len(ordered)}) |"


def union_ns(intervals):
    """구간 합집합 길이. 병렬 대기를 중복 합산하지 않는다."""
    total, end = 0, None
    for lo, hi in sorted(intervals):
        if end is None or lo > end:
            total, end = total + hi - lo, hi
        elif hi > end:
            total, end = total + hi - end, hi
    return total


def token_cell(values):
    """관측값 합과 미확인 수. 미확인을 0으로 바꾸지 않는다."""
    known = [v for v in values if v is not None]
    missing = len(values) - len(known)
    if not known:
        return f"{UNKNOWN} {missing}" if missing else "-"
    return f"{sum(known)} ({UNKNOWN} {missing})" if missing else str(sum(known))


def safe(value):
    return value if isinstance(value, str) and MODEL.fullmatch(value) else UNKNOWN


def summarize(run_dir):
    """실행 디렉터리의 사건을 Markdown 요약으로 만든다. 같은 입력이면 같은 출력이다."""
    spec = load_run(run_dir)
    events, bad, dup = load_events(run_dir, spec)
    roles = [entry["role"] for entry in spec["roles"]]
    providers = sorted(set(spec["_providers"].values()))
    turns = match_turns(events)
    sends = deliveries(events, turns)
    by = lambda name: [e for e in events if e["event"] == name]
    out = ["# 기준선 요약", "", "| 항목 | 값 |", "| --- | --- |",
           f"| 확인 유형 | {KIND_LABELS[spec['kind']]} |",
           f"| 기준 커밋 | {safe(spec.get('revision'))} |",
           f"| 세션 | {safe(spec.get('session_name'))} |",
           f"| 사건 | 유효 {len(events)} · 손상 {bad} · 중복 {dup} |", ""]

    out += ["## 역할", "", "| 역할 | 공급자 | CLI | 설정 모델 | 관측 모델 | 추론 강도 | 인증 |", "| --- | --- | --- | --- | --- | --- | --- |"]
    for entry in spec["roles"]:
        seen = sorted({e["model"] for e in events if e["role"] == entry["role"] and e["model"]})
        out.append(f"| {entry['role']} | {entry['provider']} | {safe(entry.get('cli_version'))} | {safe(entry.get('model'))} | "
                   f"{', '.join(seen) or UNKNOWN} | {safe(entry.get('effort'))} | {safe(entry.get('auth_mode'))} |")

    # 기동: setup_started마다 한 구간으로 보고 그 구간 안의 첫 관측만 쓴다.
    segments = []
    for ev in events:
        if ev["event"] == "setup_started":
            segments.append({"t0": ev["mono_ns"], "pre": None, "ready": {}, "hook": {}})
        elif segments:
            seg, dt = segments[-1], ev["mono_ns"] - segments[-1]["t0"]
            if ev["event"] == "preflight_finished" and ev["outcome"] == "ok" and seg["pre"] is None:
                seg["pre"] = dt
            elif ev["event"] == "pane_ready" and ev["outcome"] == "ok" and ev["role"]:
                seg["ready"].setdefault(ev["role"], dt)
            elif ev["event"] == "hook_seen" and ev["role"]:
                seg["hook"].setdefault(ev["role"], dt)
    out += ["", "## 기동", "", "| 구간 | 관측/분모 | 중앙값 | P95 (n) |", "| --- | --- | --- | --- |",
            stat_row("사전 점검", [s["pre"] for s in segments if s["pre"] is not None], len(segments))]
    for key, label in (("ready", "파인 준비"), ("hook", "첫 훅")):
        for role in roles:
            out.append(stat_row(f"{label} · {role}", [s[key][role] for s in segments if role in s[key]], len(segments)))

    out += ["", f"## 전달 (요청 {len(sends)}건)", "", "| 지연 | 관측/분모 | 중앙값 | P95 (n) |", "| --- | --- | --- | --- |"]
    for key, label in (("total", "총 전달"), ("idle", "유휴 후 전달"), ("turn", "수신 턴")):
        out.append(stat_row(label, [d[key] for d in sends if d[key] is not None], len(sends)))

    counts = [(status, sum(d["status"] == status for d in sends)) for status in ("수신", "오배달", "중복", "유실 확인", UNKNOWN)]
    counts += [(f"시도 실패 · {o}", sum(e["outcome"] == o for e in by("attempt_failed"))) for o in sorted(OUTCOMES["attempt_failed"])]
    counts += [(f"전달 실패 · {o}", sum(e["outcome"] == o for e in by("delivery_failed"))) for o in sorted(OUTCOMES["delivery_failed"])]
    counts += [("수동 복구", len(by("manual_recovery"))),
               ("기동 실패", sum(e["outcome"] == "failed" for e in by("preflight_finished") + by("pane_ready")))]
    out += ["", "| 상태 | 건수 |", "| --- | --- |", *(f"| {label} | {n} |" for label, n in counts)]

    out += ["", "## 턴", "", "| 공급자 | 시작 | 종료 연결 | 중단 | 미연결 |", "| --- | --- | --- | --- | --- |"]
    for provider in providers:
        own = [t for t in turns if t["start"]["provider"] == provider]
        out.append(f"| {provider} | {len(own)} | " + " | ".join(str(sum(t["state"] == s for t in own)) for s in ("stopped", "interrupted", "open")) + " |")

    # 사용량: 같은 usage_id의 중복 사건은 한 번만 센다.
    seen_ids, usages = set(), []
    for ev in by("usage"):
        if ev["usage_id"]:
            if (ev["provider"], ev["usage_id"]) in seen_ids:
                continue
            seen_ids.add((ev["provider"], ev["usage_id"]))
        usages.append(ev)
    per_turn = {}
    for ev in usages:
        if ev["usage_scope"] == "attempt" and ev["session_id"] and ev["turn_id"]:
            per_turn.setdefault((ev["provider"], ev["session_id"], ev["turn_id"]), []).append(ev)
    turn_key = lambda t: (t["start"]["provider"], t["start"]["session_id"], t["start"]["turn_id"])

    def task_tokens(task_turns, provider):
        """작업의 공급자별 입력/출력 합. 연결되지 않은 턴이나 빠진 값이 하나라도 있으면 미확인."""
        own = [t for t in task_turns if t["start"]["provider"] == provider]
        if not own:
            return "-"
        rows = [per_turn.get(turn_key(t)) for t in own]
        if not all(rows) or any(u[f] is None for r in rows for u in r for f in ("input_tokens", "output_tokens")):
            return UNKNOWN
        return f"{sum(u['input_tokens'] for r in rows for u in r)}/{sum(u['output_tokens'] for r in rows for u in r)}"

    started = {}
    for ev in by("task_started"):
        started.setdefault(ev["task_id"], ev)
    finished = {}
    for ev in by("task_finished"):
        finished.setdefault(ev["task_id"], ev)
    groups = {}
    rows = []
    for tid, start in started.items():
        end = finished.get(tid)
        took = end["mono_ns"] - start["mono_ns"] if end and end["mono_ns"] >= start["mono_ns"] else None
        groups.setdefault((start["case_type"] or UNKNOWN, start["warmth"] or UNKNOWN), []).append(took)
        msgs = [d for d in sends if d["send"]["task_id"] == tid]
        wait = union_ns([(d["send"]["mono_ns"], d["send"]["mono_ns"] + d["total"]) for d in msgs if d["total"] is not None])
        got = sum(d["status"] in ("수신", "중복") for d in msgs)
        task_turns = [t for t in turns if t["start"]["task_id"] == tid]
        rows.append(f"| {tid[:8]} | {start['case_type'] or UNKNOWN} | {start['warmth'] or UNKNOWN} | "
                    f"{end['outcome'] if end and end['outcome'] else UNKNOWN} | {fmt_ms(took) if took is not None else UNKNOWN} | "
                    f"{len(msgs)} | {got} | {fmt_ms(wait) if got else UNKNOWN} | "
                    + " | ".join(task_tokens(task_turns, p) for p in providers) + " |")
    out += ["", f"## 작업 (시작 {len(started)}건)", "", "| 유형 · 준비 | 관측/분모 | 중앙값 | P95 (n) |", "| --- | --- | --- | --- |"]
    out += [stat_row(f"{case} · {warm}", [v for v in values if v is not None], len(values)) for (case, warm), values in sorted(groups.items())]
    out += ["", "| 작업 | 유형 | 준비 | 결과 | 소요 | 메시지 | 수신 | 전달 대기 | " + " | ".join(f"{p} 입력/출력" for p in providers) + " |",
            "| --- " * (8 + len(providers)) + "|", *rows]

    out += ["", "## 사용량", "", "공급자별 입력·캐시 의미가 달라 공급자 간 합산하지 않는다. 미확인은 0이 아니다.", "",
            "| 공급자 | 범위 | 단위 | 입력 | 캐시 읽기 | 캐시 쓰기 | 출력 |", "| --- | --- | --- | --- | --- | --- | --- |"]
    for provider in providers:
        attempts = [u for u in usages if u["provider"] == provider and u["usage_scope"] == "attempt"]
        if attempts:
            out.append(f"| {provider} | attempt | 시도 {len(attempts)} | " + " | ".join(token_cell([u[f] for u in attempts]) for f in sorted(TOKEN_FIELDS, key=FIELDS.index)) + " |")
        sessions = {}
        for u in usages:
            if u["provider"] == provider and u["usage_scope"] == "session_cumulative":
                sessions.setdefault((u["role"], u["session_id"]), []).append(u)
        if sessions:
            cells = []
            for field in sorted(TOKEN_FIELDS, key=FIELDS.index):
                deltas = []
                for (_, sid), seq in sessions.items():
                    values = [u[field] for u in seq if u[field] is not None]
                    # 기준값 없이 시작한 세션이나 감소(재시작)한 누적값은 차분하지 않는다.
                    ok = sid and len(values) >= 2 and all(a <= b for a, b in zip(values, values[1:]))
                    deltas.append(values[-1] - values[0] if ok else None)
                cells.append(token_cell(deltas))
            out.append(f"| {provider} | session_cumulative | 세션 {len(sessions)} | " + " | ".join(cells) + " |")
    out += ["", "| 공급자 | 사용량 연결 턴 |", "| --- | --- |"]
    for provider in providers:
        own = [t for t in turns if t["start"]["provider"] == provider]
        out.append(f"| {provider} | {sum(1 for t in own if t['start']['turn_id'] and turn_key(t) in per_turn)}/{len(own)} |")
    return "\n".join(out) + "\n"


def cmd_summarize(args):
    """summarize RUN_DIR"""
    if len(args) != 1:
        raise Fail("EUSAGE")
    sys.stdout.write(summarize(args[0]))


def main(argv):
    """하위 명령을 실행하고 실패를 고정 코드로 바꾼다."""
    command, args = (argv[0], argv[1:]) if argv else ("", [])
    if command == "hook":
        # 훅은 기존 흐름을 막지 않도록 어떤 실패도 출력 없이 0으로 끝낸다.
        try:
            cmd_hook(args)
        except Exception:  # noqa: BLE001 - 미관측으로 처리
            pass
        return 0
    commands = {"record": cmd_record, "verify": cmd_verify, "summarize": cmd_summarize}
    try:
        if command not in commands:
            raise Fail("EUSAGE")
        commands[command](args)
    except Fail as error:
        print(f"team-baseline: {error}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
