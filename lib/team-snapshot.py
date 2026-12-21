"""검증한 변경본을 식별자로 고정하고, 판정이 그 변경본에 아직 유효한지 대조한다.

사용법 (저장소 안 어느 디렉터리에서나 실행, 경로는 저장소 루트 기준):
  id      [--base REV] [PATH...]                       현재 워킹트리 변경본의 식별자를 출력한다
  record  --task T --stage S --expect ID [--base REV] [--role R] [--status pass|fail]
          [--check "명령=종료코드"]... [--evidence 경로]... [PATH...]
                                                       판정을 기록하고 식별자를 출력한다
  verify  --task T --stage S... [--staged | --commit REV]
                                                       요구 단계의 최신 판정이 대상 내용과 같은지 대조한다
  status  --task T                                     단계별 판정과 유효 여부를 출력한다
  checks  --task T [PATH...]                           지금 변경본에 이미 기록된 검사 명령과 종료 코드를 출력한다
  start   --task T --kind K [--stage S]... [--budget N] 작업 유형과 필수 단계를 고정한다(추가만 가능), 토큰 예산은 처음 값 유지
  hold    --task T --reason R [--stage S] [--resume R] 작업을 보류하고 재개 지점을 남긴다
  release --task T --reason R                          사용자 결정 뒤 보류를 푼다

변경본 식별자는 기준 커밋과 경로별 "모드 blob"(삭제는 null)의 sha256이다. 실행 비트와 심볼릭 링크 대상도 포함한다.
PATH를 생략하면 기준 커밋 대비 변경 경로와 추적되지 않은 새 파일(.gitignore 제외)을 모두 쓴다.
record는 검증을 시작할 때 id로 받은 식별자(--expect)가 지금 내용과 같아야 기록한다. 검증 중 바뀐 내용에 판정을 붙이지 않는다.
pass 판정에 종료 코드가 0이 아닌 검사가 있으면 기록하지 않는다.
같은 변경본의 tests 단계(team-lead가 구현 자식의 테스트 결과를 기록)를 record --reuse-checks로 판정에 붙이면 같은 명령을 다시
돌리지 않는다. 붙인 검사는 reused로 표시한다. 하이브리드 review 통과는 직접 돌리거나 붙인 검사가 하나 이상 있어야 한다.
판정 기록은 커밋되지 않도록 git 공용 디렉터리의 team-approvals/<task>.jsonl에 덧붙인다.
verify --staged는 인덱스를 write-tree로 한 번에 고정해 대조하고, 대조 뒤 인덱스가 다시 바뀌었으면 실패한다.
verify --commit REV는 커밋된 트리와 부모를 대조한다. 커밋 직후 다시 실행해 스테이징과 커밋 사이의 변경도 막는다.
start로 고정한 필수 단계는 verify에서 호출자가 빼도 함께 대조하고, 빠진 지정 자체를 실패로 보고한다.
판정자(actor)는 --role 문자열이 아니라 실행한 tmux 파인의 @role에서 읽는다. 하이브리드 작업(@team_mode=hybrid)은
review, ui-review, doc-review를 code-reviewer 파인만, criteria를 team-lead 파인(설계 자식의 대조)만 기록할 수 있다.
판정자 파인은 TMUX_PANE의 pane_pid가 이 프로세스의 조상일 때만 인정한다. 다른 파인을 가장하거나, 재기동으로 세대가 바뀐 파인의
이전 프로세스가 늦게 기록하면 판정자는 "-"이다. 하이브리드 방식은 파인이나 작업 기록 중 하나라도 hybrid면 적용하고 되돌리지 않는다.
하이브리드 작업은 start가 있어야 기록하고 대조한다(hold만으로 만든 기록은 start가 아니다). start와 release는 team-lead 파인만 한다.
같은 변경본, 단계, 판정자, 상태의 재전송은 한 번만 반영한다. 검증 중 바뀐 변경본의 늦은 판정은 superseded로 남기고 대조에서 뺀다.
같은 단계에서 반려된 변경본에 늦게 온 통과는 받지 않는다. 내용을 고친 새 변경본으로 다시 검증한다.
필수 단계는 criteria, ui-review, review 순서로 통과해야 한다. 앞 단계가 같은 변경본으로 통과하기 전의 통과는 받지 않고 verify도 순서를 대조한다.
작업 기록과 원장 갱신은 작업별 잠금(flock) 안에서 한다. 동시 start의 필수 단계 합집합과 동시 재전송의 중복 제거가 유실되지 않는다.
하이브리드 작업은 수정 왕복(반려된 변경본) 두 번 뒤 세 번째 반려에서 보류하고, 보류 중에는 verify가 실패한다.
종료 코드: 0 유효, 1 낡음, 불일치, 판정 없음, 보류, 2 사용법 오류.
"""

import argparse
import contextlib
import datetime
import fcntl
import hashlib
import json
import os
import re
import stat
import subprocess
import sys
import urllib.parse


def git(*args, check=True):
    """git 출력(str). check=False면 실패 시 None."""
    result = subprocess.run(["git", *args], capture_output=True, text=True)
    if result.returncode != 0:
        if check:
            sys.exit(f"git {' '.join(args)} 실패: {result.stderr.strip()}")
        return None
    return result.stdout


def resolve_base(base):
    return git("rev-parse", "--verify", f"{base}^{{commit}}").strip()


def changed_paths(base, tree=None):
    """기준 커밋 대비 변경 경로. tree가 있으면 그 트리 기준, 없으면 워킹트리와 새 파일까지."""
    if tree:
        out = git("diff-tree", "-r", "--name-only", "-z", base, tree)
    else:
        out = git("diff", "--name-only", "-z", base) + git("ls-files", "--others", "--exclude-standard", "-z")
    return sorted({p for p in out.split("\0") if p})


def hash_bytes(data):
    result = subprocess.run(["git", "hash-object", "--no-filters", "--stdin"], input=data, capture_output=True, check=True)
    return result.stdout.decode().strip()


def worktree_entry(path):
    """git 트리와 같은 "모드 blob" 형식. 실행 비트와 심볼릭 링크 대상도 식별자에 들어간다."""
    try:
        info = os.lstat(path)
    except FileNotFoundError:
        return None
    if stat.S_ISLNK(info.st_mode):
        return "120000 " + hash_bytes(os.fsencode(os.readlink(path)))
    if not stat.S_ISREG(info.st_mode):
        return "other"
    mode = "100755" if info.st_mode & stat.S_IXUSR else "100644"
    # 경로를 넘겨 git add와 같은 정규화(eol, clean 필터)를 거친 blob을 얻는다. CRLF 체크아웃도 인덱스와 같게 본다.
    return mode + " " + git("hash-object", "--", path).strip()


def tree_entries(tree, paths):
    out = git("ls-tree", "-r", "-z", "--full-tree", tree, "--", *paths) if paths else ""
    found = {}
    for item in out.split("\0"):
        if item:
            meta, name = item.split("\t", 1)
            mode, _, blob = meta.split()
            found[name] = f"{mode} {blob}"
    return {p: found.get(p) for p in paths}


def revision(base, paths, tree=None):
    """(식별자, {경로: "모드 blob"}) — 같은 기준과 내용이면 같은 식별자다. tree가 있으면 그 트리 내용으로 계산한다."""
    paths = sorted(set(paths))
    files = tree_entries(tree, paths) if tree else {p: worktree_entry(p) for p in paths}
    payload = json.dumps({"base": base, "files": files}, sort_keys=True).encode()
    return "sha256:" + hashlib.sha256(payload).hexdigest(), files


def to_root(paths):
    """경로는 Changed files처럼 저장소 루트 기준이다. 역할 작업 디렉터리(.team/<역할>)에서 실행해도 같은 파일을 가리키도록 루트로 이동한다."""
    top = git("rev-parse", "--show-toplevel").strip()
    rel = []
    for p in paths:
        r = os.path.normpath(os.path.relpath(p, top) if os.path.isabs(p) else p)
        parts = r.split(os.sep)
        if r in (".", "") or ".." in parts or parts[0] == ".git":
            sys.exit(f"저장소 밖이거나 허용하지 않는 경로: {p}")
        # 중간 디렉터리가 심볼릭 링크면 저장소 밖 파일을 읽거나 쓸 수 있다. 마지막 요소의 링크는 내용(대상 경로)으로 다룬다.
        for depth in range(1, len(parts)):
            if os.path.islink(os.path.join(top, *parts[:depth])):
                sys.exit(f"심볼릭 링크 디렉터리를 거치는 경로: {p}")
        rel.append("/".join(parts))
    os.chdir(top)
    return rel


def check_name(value, label):
    """파일 이름으로 쓰는 값은 영문, 숫자, . _ -만 허용하고 점으로 시작하지 않는다(.., 숨김 파일 차단)."""
    if not re.fullmatch(r"[A-Za-z0-9_-][A-Za-z0-9._-]{0,63}", value):
        sys.exit(f"{label}는 영문, 숫자, . _ -만 쓰고 점으로 시작하지 않는다: {value}")


def ledger(task):
    check_name(task, "Task ID")
    common = git("rev-parse", "--path-format=absolute", "--git-common-dir").strip()
    return os.path.join(common, "team-approvals", task + ".jsonl")


# 작업 유형별 필수 단계. 하이브리드 기획서(docs/hybrid-orchestration.md)의 작업 유형 표와 같다.
KINDS = {
    "investigation": [], "small": ["review"], "planned": ["criteria", "review"],
    "ui": ["ui-review", "review"], "ui-planned": ["criteria", "ui-review", "review"], "doc": ["doc-review"],
}
# 하이브리드 작업에서 단계별로 기록할 수 있는 파인 역할.
AUTHORITY = {"review": {"code-reviewer"}, "ui-review": {"code-reviewer"}, "doc-review": {"code-reviewer"},
             "criteria": {"team-lead"}}
REWORK_LIMIT = 2
# 필수 단계의 통과 순서. 뒤 단계의 통과는 앞 단계가 같은 변경본으로 통과한 뒤에만 받는다.
ORDER = ["criteria", "ui-review", "review"]
MODES = ("", "six", "hybrid")


def parent_pid(pid):
    try:
        with open(f"/proc/{pid}/stat", encoding="ascii", errors="replace") as handle:
            return int(handle.read().rsplit(")", 1)[1].split()[1])
    except (OSError, IndexError, ValueError):
        out = subprocess.run(["ps", "-o", "ppid=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
        return int(out) if out.isdigit() else 0


def pid_namespace_hidden(pid):
    """별도 PID 네임스페이스(샌드박스) 안이면 True. 파인 프로세스가 보이지 않거나 NSpid가 여러 단계다."""
    if not os.path.isdir("/proc/self"):
        return False
    try:
        with open("/proc/self/status", encoding="ascii", errors="replace") as handle:
            nspid = next((line.split()[1:] for line in handle if line.startswith("NSpid:")), [])
    except OSError:
        nspid = []
    return len(nspid) > 1 or not os.path.exists(f"/proc/{pid}")


def descends_from(ancestor):
    pid = os.getpid()
    for _ in range(128):
        if pid == ancestor:
            return True
        if pid <= 1:
            return False
        pid = parent_pid(pid)
    return False


def pane_context():
    """(파인 @role, 세션 @team_mode, 파인 세대 pane_pid). tmux 밖이거나 조회에 실패하면 ("-", "", None).
    pane_pid가 이 프로세스의 조상이 아니면(다른 파인 가장, 재기동 전 세대의 늦은 프로세스) 판정자를 "-"로 본다."""
    pane = os.environ.get("TMUX_PANE")
    if not pane:
        return "-", "", None
    try:
        out = subprocess.run(["tmux", "display-message", "-p", "-t", pane, "#{@role}|#{@team_mode}|#{pane_pid}"],
                             capture_output=True, text=True, timeout=10).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return "-", "", None
    role, _, rest = out.partition("|")
    mode, _, pid = rest.partition("|")
    if mode not in MODES:
        sys.exit(f"알 수 없는 @team_mode: {mode}")
    if not pid.isdigit() or not descends_from(int(pid)):
        if pid.isdigit() and pid_namespace_hidden(int(pid)):
            print("참고: 별도 PID 네임스페이스(샌드박스)에서 실행해 파인을 확인할 수 없다. 판정자는 -다. 샌드박스 밖(파인 셸)에서 기록한다",
                  file=sys.stderr)
        return "-", mode, None
    return role or "-", mode, int(pid)


def is_hybrid(meta, pane_mode):
    return pane_mode == "hybrid" or (meta or {}).get("mode") == "hybrid"


@contextlib.contextmanager
def task_lock(task, shared=False):
    """작업별 잠금. 기록은 배타 잠금으로 읽기-판단-쓰기를 묶고, 대조는 공유 잠금으로 진행 중인 기록이 끝난 뒤의 상태를 읽는다."""
    path = ledger(task)[:-len(".jsonl")] + ".lock"
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    fd = os.open(path, os.O_RDWR | os.O_CREAT, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_SH if shared else fcntl.LOCK_EX)
        yield
    finally:
        os.close(fd)


def meta_path(task):
    return ledger(task)[:-len(".jsonl")] + ".task.json"


def read_meta(task):
    try:
        with open(meta_path(task), encoding="utf-8") as handle:
            return json.load(handle)
    except FileNotFoundError:
        return None


def write_meta(task, meta):
    path = meta_path(task)
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    tmp = f"{path}.{os.getpid()}.tmp"
    with open(tmp, "w", encoding="utf-8") as handle:
        json.dump(meta, handle, ensure_ascii=False)
    os.replace(tmp, path)


def append_record(task, entry):
    path = ledger(task)
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    try:
        os.write(fd, (json.dumps(entry, ensure_ascii=False) + "\n").encode())
    finally:
        os.close(fd)


def now():
    return datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")


def read_records(task):
    try:
        with open(ledger(task), encoding="utf-8") as handle:
            return [json.loads(line) for line in handle if line.strip()]
    except FileNotFoundError:
        return []


def latest_by_stage(records):
    """단계별 마지막 유효 판정. 원장 위치(_at)를 붙여 단계 간 순서를 대조한다."""
    latest = {}
    for index, record in enumerate(records):
        if not record.get("superseded"):
            latest[record["stage"]] = dict(record, _at=index)
    return latest


def predecessors(stage, required):
    return [s for s in ORDER[:ORDER.index(stage)] if s in required] if stage in ORDER else []


def staleness(record, tree=None, parent=None):
    """판정이 지금 낡았으면 이유 목록, 유효하면 빈 목록. tree가 있으면 그 트리(인덱스나 커밋)와 parent를 대조한다."""
    reasons = []
    current, files = revision(record["base"], record["files"], tree)
    if current != record["revision"]:
        changed = [p for p, b in files.items() if b != record["files"].get(p)]
        reasons.append("내용 변경 " + ", ".join(changed))
    if tree:
        extra = [p for p in changed_paths(record["base"], tree) if p not in record["files"]]
        if extra:
            reasons.append("승인 범위 밖 변경 " + ", ".join(extra))
        if parent != record["base"]:
            reasons.append("기준 커밋에서 움직임")
    return reasons


def parse_check(text):
    command, sep, code = text.rpartition("=")
    if not sep or not re.fullmatch(r"-?[0-9]+", code):
        sys.exit(f'--check는 "명령=종료코드" 형식이다: {text}')
    return {"command": command, "exit": int(code)}


def main(argv):
    parser = argparse.ArgumentParser(prog="snapshot")
    sub = parser.add_subparsers(dest="action", required=True)
    p_id = sub.add_parser("id")
    p_id.add_argument("--base", default="HEAD")
    p_id.add_argument("paths", nargs="*")
    p_rec = sub.add_parser("record")
    p_rec.add_argument("--task", required=True)
    p_rec.add_argument("--stage", required=True)
    p_rec.add_argument("--base", default="HEAD")
    p_rec.add_argument("--expect", required=True)
    p_rec.add_argument("--role", default=os.environ.get("TEAM_ROLE", "-"))
    p_rec.add_argument("--status", choices=["pass", "fail"], default="pass")
    p_rec.add_argument("--check", action="append", default=[])
    p_rec.add_argument("--evidence", action="append", default=[])
    p_rec.add_argument("--reuse-checks", action="store_true", help="같은 변경본 tests 단계의 검사 결과를 붙인다")
    p_rec.add_argument("paths", nargs="*")
    p_ver = sub.add_parser("verify")
    p_ver.add_argument("--task", required=True)
    p_ver.add_argument("--stage", action="append", required=True)
    target = p_ver.add_mutually_exclusive_group()
    target.add_argument("--staged", action="store_true")
    target.add_argument("--commit")
    p_st = sub.add_parser("status")
    p_st.add_argument("--task", required=True)
    p_chk = sub.add_parser("checks")
    p_chk.add_argument("--task", required=True)
    p_chk.add_argument("--base", default="HEAD")
    p_chk.add_argument("paths", nargs="*")
    p_start = sub.add_parser("start")
    p_start.add_argument("--task", required=True)
    p_start.add_argument("--kind", required=True, choices=sorted(KINDS))
    p_start.add_argument("--stage", action="append", default=[])
    p_start.add_argument("--budget", type=int, help="Task 전체 토큰 예산. 처음 준 값을 유지한다(team usage가 경고)")
    p_hold = sub.add_parser("hold")
    p_hold.add_argument("--task", required=True)
    p_hold.add_argument("--reason", required=True)
    p_hold.add_argument("--stage", default="-")
    p_hold.add_argument("--resume", default="-")
    p_rel = sub.add_parser("release")
    p_rel.add_argument("--task", required=True)
    p_rel.add_argument("--reason", required=True)
    args = parser.parse_args(argv)
    if os.environ.get("TEAM_WORKER") and args.action in ("start", "record", "hold", "release"):
        sys.exit(f"Codex 워커({os.environ['TEAM_WORKER']})는 판정을 기록하지 않는다. 결과는 team-lead에게 돌려준다")
    paths = to_root(getattr(args, "paths", []))

    if args.action == "id":
        base = resolve_base(args.base)
        print(revision(base, paths or changed_paths(base))[0])
        return 0
    if args.action == "checks":
        base = resolve_base(args.base)
        rev = revision(base, paths or changed_paths(base))[0]
        # 진행 중인 기록이 끝난 뒤의 원장을 본다.
        with task_lock(args.task, shared=True):
            records = read_records(args.task)
        found = [(r["stage"], r.get("actor", "-"), c) for r in records
                 if not r.get("superseded") and r["revision"] == rev for c in r.get("checks", [])]
        print(f"{args.task}: {rev}, 이미 기록된 검사 {len(found)}건")
        for stage, actor, c in found:
            print(f"{stage}, {actor}, exit {c['exit']}{', reused' if c.get('reused') else ''}: {c['command']}")
        return 0

    if args.action == "start" and args.budget is not None and args.budget <= 0:
        sys.exit("--budget은 1 이상의 토큰 수다")
    actor, pane_mode, generation = pane_context()
    if args.action in ("start", "hold", "release"):
        for stage in args.stage if args.action == "start" else []:
            check_name(stage, "단계")
        with task_lock(args.task):
            return manage(args, actor, pane_mode)

    if args.action == "record":
        with task_lock(args.task):
            return record(args, paths, actor, pane_mode, generation)
    with task_lock(args.task, shared=True):
        return check(args, pane_mode)


def manage(args, actor, pane_mode):
    """start, hold, release. 잠금 안에서 호출한다."""
    meta = read_meta(args.task) or {"task": args.task, "kinds": [], "required": [], "mode": pane_mode or "six",
                                     "held": None, "log": []}
    if is_hybrid(meta, pane_mode):
        allowed = {"start": {"team-lead"}, "release": {"team-lead"}, "hold": {"team-lead", "code-reviewer"}}[args.action]
        if actor not in allowed:
            print(f"하이브리드 작업의 {args.action}은 {', '.join(sorted(allowed))} 파인만 한다 (실행 파인: {actor})",
                  file=sys.stderr)
            return 1
        if meta["mode"] != "hybrid":
            # 일반 팀에서 시작한 작업을 하이브리드 파인이 이어받으면 하이브리드 규칙으로 올린다. 내리지는 않는다.
            meta["log"].append({"action": "mode", "by": actor, "time": now(), "detail": f"{meta['mode']} -> hybrid"})
            meta["mode"] = "hybrid"
    if args.action == "start":
        # 필수 단계는 늘리기만 한다. 나중의 start로 계획 작업을 작은 작업으로 낮출 수 없다.
        for stage in KINDS[args.kind] + args.stage:
            if stage not in meta["required"]:
                meta["required"].append(stage)
        if args.kind not in meta["kinds"]:
            meta["kinds"].append(args.kind)
        if args.budget and not meta.get("budget"):
            # 예산은 처음 준 값을 유지한다. 나중의 start로 늘려 경고를 피할 수 없다.
            meta["budget"] = args.budget
    elif args.action == "hold":
        meta["held"] = {"reason": args.reason, "stage": args.stage, "resume": args.resume, "by": actor, "time": now()}
    else:
        if not meta["held"]:
            print(f"{args.task}: 보류 상태가 아니다", file=sys.stderr)
            return 1
        meta["held"] = None
    entry = {"action": args.action, "by": actor, "time": now(),
             "detail": args.kind if args.action == "start" else args.reason}
    if args.action == "release":
        # 같은 초 안의 반려와 순서를 가르도록 해제 시점의 원장 줄 수를 남긴다(잠금 안이라 정확하다).
        entry["records"] = len(read_records(args.task))
    meta["log"].append(entry)
    write_meta(args.task, meta)
    print(f"{args.task}: 필수 단계 {', '.join(meta['required']) or '없음'}"
          + (f", 보류({meta['held']['reason']})" if meta["held"] else ""))
    return 0


def evidence_exists(item):
    """화면 증거는 호스트가 있는 http(s) URL이거나 실제로 있는 로컬 일반 파일이다. 상대 경로는 현재 위치와 저장소 루트에서 찾는다."""
    if re.match(r"https?://", item, re.I):
        try:
            return bool(urllib.parse.urlsplit(item).hostname)
        except ValueError:
            return False
    path = item.split("#", 1)[0]
    if not path:
        return False
    if os.path.isabs(path):
        return os.path.isfile(path)
    root = (git("rev-parse", "--show-toplevel", check=False) or "").strip()
    return any(os.path.isfile(os.path.join(base, path)) for base in (os.getcwd(), root) if base)


def started(meta):
    return bool(meta and meta.get("kinds"))


def record(args, paths, actor, pane_mode, generation):
    """판정 기록. 잠금 안에서 호출한다."""
    meta = read_meta(args.task)
    hybrid = is_hybrid(meta, pane_mode)
    if hybrid and not started(meta):
        print("하이브리드 작업은 team-lead가 snapshot start로 작업 유형을 먼저 고정한다", file=sys.stderr)
        return 1
    if hybrid and args.stage in AUTHORITY and actor not in AUTHORITY[args.stage]:
        print(f"{args.stage} 판정은 {', '.join(sorted(AUTHORITY[args.stage]))} 파인만 기록한다 (실행 파인: {actor})",
              file=sys.stderr)
        return 1
    base = resolve_base(args.base)
    paths = paths or changed_paths(base)
    if not paths:
        sys.exit("기록할 변경 경로가 없다")
    rev, files = revision(base, paths)
    all_records = read_records(args.task)
    # 검증을 시작할 때 받은 식별자와 다르면 검증 중에 내용이 바뀐 것이다. 낡은 판정을 남기지 않는다.
    if args.expect != rev:
        # 늦게 도착한 이전 변경본의 판정은 기록만 남기고 대조에서 뺀다. 같은 늦은 판정의 재전송은 한 번만 남긴다.
        late = {"task": args.task, "stage": args.stage, "role": args.role, "actor": actor, "status": args.status,
                "revision": args.expect, "superseded": True, "current": rev}
        if not any(r.get("superseded") and all(r.get(k) == v for k, v in late.items()) for r in all_records):
            append_record(args.task, dict(late, generation=generation, time=now()))
        print(f"변경본이 검증 시작 뒤 바뀌었다: 기대 {args.expect}, 현재 {rev}", file=sys.stderr)
        return 1
    checks = [parse_check(c) for c in args.check]
    if args.reuse_checks:
        # 같은 변경본에서 이미 돌린 테스트 결과(tests 단계)를 다시 돌리지 않고 붙인다. 출처를 reused로 남긴다.
        # 같은 명령은 마지막 결과만 쓴다. 나중에 실패한 검사를 앞선 성공으로 덮지 않는다.
        known = {c["command"] for c in checks}
        for r in reversed(all_records):
            if r.get("superseded") or r["stage"] != "tests" or r["revision"] != rev:
                continue
            for c in r.get("checks", []):
                if c["command"] not in known:
                    known.add(c["command"])
                    checks.append(dict(c, reused=r.get("actor", "-")))
    failed = [c["command"] for c in checks if c["exit"] != 0]
    # 하이브리드 코드 승인은 실제로 돌린 검사 결과가 있어야 한다. 화면 검수는 증거 경로가 있어야 한다.
    if hybrid and args.status == "pass" and args.stage in ("review", "doc-review") and not checks:
        print(f"{args.stage} 통과에는 실행한 검사 결과(--check \"명령=종료코드\")가 하나 이상 필요하다", file=sys.stderr)
        return 1
    if hybrid and args.status == "pass" and args.stage == "ui-review":
        if not args.evidence:
            print("ui-review 통과에는 화면 증거 경로(--evidence)가 필요하다", file=sys.stderr)
            return 1
        missing = [e for e in args.evidence if not evidence_exists(e)]
        if missing:
            print("화면 증거를 찾을 수 없다(로컬 경로 또는 http(s) URL): " + ", ".join(missing), file=sys.stderr)
            return 1
    if args.status == "pass" and failed:
        print("실패한 검사가 있어 pass로 기록하지 않는다: " + ", ".join(failed), file=sys.stderr)
        return 1
    records = [r for r in all_records if not r.get("superseded")]
    latest = latest_by_stage(all_records)
    last = latest.get(args.stage)
    before = predecessors(args.stage, meta["required"]) if started(meta) else []
    if args.status == "pass":
        # 같은 단계에서 반려된 변경본에 늦게 온 통과(이전 통과의 재전송 포함)가 반려를 덮지 않는다.
        # 사용자 결정(release) 뒤의 통과는 받는다.
        # 해제 뒤의 반려인지는 해제 때 남긴 원장 줄 수로 가른다. 예전 기록은 같은 초를 해제 뒤로 본다.
        releases = [e for e in (meta or {}).get("log", []) if e["action"] == "release"]
        last_release = releases[-1] if releases else None

        def after_release(index, r):
            if not last_release:
                return True
            if "records" in last_release:
                return index >= last_release["records"]
            return r["time"] >= last_release["time"]
        if any(r["stage"] == args.stage and r["revision"] == rev and r["status"] == "fail"
               and not r.get("superseded") and after_release(i, r) for i, r in enumerate(all_records)):
            print(f"{args.stage}: 이 변경본은 이미 반려됐다. 고친 새 변경본으로 다시 검증한다", file=sys.stderr)
            return 1
        pending = [s for s in before
                   if not (latest.get(s) and latest[s]["status"] == "pass" and latest[s]["revision"] == rev)]
        if pending:
            print(f"{args.stage} 통과는 {', '.join(pending)} 통과(같은 변경본) 뒤에만 기록한다", file=sys.stderr)
            return 1
    if (last and (last["revision"], last["status"], last.get("actor", "-")) == (rev, args.status, actor)
            and all(latest[s]["_at"] < last["_at"] for s in before if s in latest)):
        # 같은 판정의 재전송은 한 번만 반영한다. 앞 단계가 그 뒤에 다시 기록됐으면 순서를 맞추도록 새로 남긴다.
        print(f"참고: 같은 변경본의 같은 판정이 이미 있다 ({args.stage}, {last['time']})", file=sys.stderr)
        print(rev)
        return 0
    for item in (c for c in checks if not c.get("reused")):
        # 같은 변경본에서 같은 명령을 다시 돌렸는지 남겨 증거 재수집을 계측한다.
        for old in records:
            if old["revision"] == rev and any(c["command"] == item["command"] for c in old.get("checks", [])):
                print(f"참고: 같은 변경본의 같은 명령 결과가 이미 있다 ({old['stage']}, {old['role']}): {item['command']}",
                      file=sys.stderr)
                break
    rejected = {r["revision"] for r in records if r["status"] == "fail" and r["revision"] != rev}
    entry = {
        "task": args.task, "stage": args.stage, "role": args.role, "actor": actor, "generation": generation,
        "status": args.status,
        "round": 1 + len({r["revision"] for r in records if r["stage"] == args.stage and r["status"] == "fail"
                          and r["revision"] != rev}),
        "revision": rev, "base": base, "files": files, "checks": checks, "evidence": args.evidence, "time": now(),
    }
    append_record(args.task, entry)
    if hybrid and args.status == "fail" and len(rejected | {rev}) > REWORK_LIMIT:
        # 수정 왕복 한도를 넘으면 미해결 근거를 남기고 보류한다. 통과나 예산 소진으로 승인하지 않는다.
        meta["held"] = {"reason": f"수정 왕복 {REWORK_LIMIT}회 뒤 다시 반려", "stage": args.stage,
                        "resume": f"사용자 결정 뒤 snapshot release, 미해결 근거 {', '.join(args.evidence) or '-'}",
                        "by": actor, "time": now()}
        meta["log"].append({"action": "hold", "by": actor, "time": now(), "detail": "rework limit"})
        write_meta(args.task, meta)
        print(f"보류: {meta['held']['reason']}", file=sys.stderr)
    print(rev)
    return 0


def check(args, pane_mode):
    """status와 verify. 읽기만 한다."""
    records = read_records(args.task)
    latest = latest_by_stage(records)
    meta = read_meta(args.task)
    if args.action == "status":
        if meta:
            print(f"{args.task}: 작업 유형 {', '.join(meta['kinds']) or '-'}, 필수 단계 {', '.join(meta['required']) or '없음'}, "
                  f"방식 {'hybrid' if is_hybrid(meta, pane_mode) else meta['mode']}")
            if meta["held"]:
                held = meta["held"]
                print(f"보류: {held['reason']}, 단계 {held['stage']}, 재개 {held['resume']}, {held['by']}, {held['time']}")
        late = sum(1 for r in records if r.get("superseded"))
        if late:
            print(f"참고: 대조에서 뺀 늦은 판정 {late}건")
        if not latest:
            print(f"{args.task}: 판정 기록 없음")
        for stage, rec in latest.items():
            reasons = staleness(rec)
            state = "보류(재검증 필요: " + "; ".join(reasons) + ")" if reasons else "유효"
            print(f"{stage}, {rec['role']}, {rec.get('actor', '-')}, {rec['status']}, "
                  f"{rec['revision'][:19]}, {rec['time']}, {state}")
        return 0

    # verify: 요구한 단계가 모두 pass이고 같은 변경본이며 대상 내용과 같아야 한다.
    tree = parent = None
    if args.staged:
        # 인덱스를 트리 하나로 고정해 대조 중 경로별 읽기 사이의 변경을 배제한다.
        tree = git("write-tree").strip()
        parent = resolve_base("HEAD")
    elif args.commit:
        commit = resolve_base(args.commit)
        tree = git("rev-parse", commit + "^{tree}").strip()
        parent = (git("rev-parse", "--verify", "-q", commit + "^", check=False) or "").strip() or None
    ok = True
    stages = list(args.stage)
    hybrid = is_hybrid(meta, pane_mode)
    if hybrid and not started(meta):
        print("실패: 작업 유형 기록 없음. team-lead가 snapshot start --task ... --kind ...로 먼저 고정한다")
        ok = False
    if meta:
        if meta["held"]:
            print(f"실패: 보류 중 ({meta['held']['reason']}). 재개 지점 {meta['held']['resume']}")
            ok = False
        missing = [s for s in meta["required"] if s not in stages]
        if missing:
            # 빠진 단계도 대조하되, 지정 누락 자체를 실패로 남겨 호출 절차의 결함을 드러낸다.
            print(f"실패: 필수 단계 지정 누락 {', '.join(missing)} (작업 유형 {', '.join(meta['kinds'])})")
            ok = False
            stages += missing
    revisions = set()
    for stage in stages:
        rec = latest.get(stage)
        if rec is None:
            print(f"실패 {stage}: 판정 기록 없음")
            ok = False
            continue
        revisions.add(rec["revision"])
        reasons = staleness(rec, tree, parent)
        if rec["status"] != "pass":
            reasons.insert(0, "판정이 pass가 아님")
        if hybrid and stage in AUTHORITY and rec.get("actor", "-") not in AUTHORITY[stage]:
            reasons.insert(0, f"판정자 {rec.get('actor', '-')}에게 권한 없음")
        early = [s for s in predecessors(stage, meta["required"] if started(meta) else [])
                 if s in latest and latest[s]["_at"] > rec["_at"]]
        if early:
            reasons.append(f"{', '.join(early)} 통과보다 먼저 기록됨")
        if reasons:
            print(f"실패 {stage}: " + "; ".join(reasons))
            ok = False
        else:
            print(f"유효 {stage}: {rec['revision']}")
    if len(revisions) > 1:
        print("실패: 단계별 판정의 변경본이 서로 다르다 " + ", ".join(sorted(revisions)))
        ok = False
    if args.staged and git("write-tree").strip() != tree:
        print("실패: 대조 중 인덱스가 바뀌었다. 다시 스테이징 내용을 확인한다")
        ok = False
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
