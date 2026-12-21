"""검증한 변경본을 식별자로 고정하고, 판정이 그 변경본에 아직 유효한지 대조한다.

사용법 (저장소 안 어느 디렉터리에서나 실행, 경로는 저장소 루트 기준):
  id      [--base REV] [PATH...]                       현재 워킹트리 변경본의 식별자를 출력한다
  record  --task T --stage S --expect ID [--base REV] [--role R] [--status pass|fail]
          [--check "명령=종료코드"]... [--evidence 경로]... [PATH...]
                                                       판정을 기록하고 식별자를 출력한다
  verify  --task T --stage S... [--staged | --commit REV]
                                                       요구 단계의 최신 판정이 대상 내용과 같은지 대조한다
  status  --task T                                     단계별 판정과 유효 여부를 출력한다

변경본 식별자는 기준 커밋과 경로별 "모드 blob"(삭제는 null)의 sha256이다. 실행 비트와 심볼릭 링크 대상도 포함한다.
PATH를 생략하면 기준 커밋 대비 변경 경로와 추적되지 않은 새 파일(.gitignore 제외)을 모두 쓴다.
record는 검증을 시작할 때 id로 받은 식별자(--expect)가 지금 내용과 같아야 기록한다. 검증 중 바뀐 내용에 판정을 붙이지 않는다.
pass 판정에 종료 코드가 0이 아닌 검사가 있으면 기록하지 않는다.
판정 기록은 커밋되지 않도록 git 공용 디렉터리의 team-approvals/<task>.jsonl에 덧붙인다.
verify --staged는 인덱스를 write-tree로 한 번에 고정해 대조하고, 대조 뒤 인덱스가 다시 바뀌었으면 실패한다.
verify --commit REV는 커밋된 트리와 부모를 대조한다. 커밋 직후 다시 실행해 스테이징과 커밋 사이의 변경도 막는다.
종료 코드: 0 유효, 1 낡음, 불일치, 판정 없음, 2 사용법 오류.
"""

import argparse
import datetime
import hashlib
import json
import os
import re
import stat
import subprocess
import sys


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


def read_records(task):
    try:
        with open(ledger(task), encoding="utf-8") as handle:
            return [json.loads(line) for line in handle if line.strip()]
    except FileNotFoundError:
        return []


def latest_by_stage(records):
    latest = {}
    for record in records:
        latest[record["stage"]] = record
    return latest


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
    p_rec.add_argument("paths", nargs="*")
    p_ver = sub.add_parser("verify")
    p_ver.add_argument("--task", required=True)
    p_ver.add_argument("--stage", action="append", required=True)
    target = p_ver.add_mutually_exclusive_group()
    target.add_argument("--staged", action="store_true")
    target.add_argument("--commit")
    p_st = sub.add_parser("status")
    p_st.add_argument("--task", required=True)
    args = parser.parse_args(argv)
    paths = to_root(getattr(args, "paths", []))

    if args.action == "id":
        base = resolve_base(args.base)
        print(revision(base, paths or changed_paths(base))[0])
        return 0

    if args.action == "record":
        base = resolve_base(args.base)
        paths = paths or changed_paths(base)
        if not paths:
            sys.exit("기록할 변경 경로가 없다")
        rev, files = revision(base, paths)
        # 검증을 시작할 때 받은 식별자와 다르면 검증 중에 내용이 바뀐 것이다. 낡은 판정을 남기지 않는다.
        if args.expect != rev:
            print(f"변경본이 검증 시작 뒤 바뀌었다: 기대 {args.expect}, 현재 {rev}", file=sys.stderr)
            return 1
        checks = [parse_check(c) for c in args.check]
        failed = [c["command"] for c in checks if c["exit"] != 0]
        if args.status == "pass" and failed:
            print("실패한 검사가 있어 pass로 기록하지 않는다: " + ", ".join(failed), file=sys.stderr)
            return 1
        records = read_records(args.task)
        for check in checks:
            # 같은 변경본에서 같은 명령을 다시 돌렸는지 남겨 증거 재수집을 계측한다.
            for old in records:
                if old["revision"] == rev and any(c["command"] == check["command"] for c in old.get("checks", [])):
                    print(f"참고: 같은 변경본의 같은 명령 결과가 이미 있다 ({old['stage']}, {old['role']}): {check['command']}",
                          file=sys.stderr)
                    break
        entry = {
            "task": args.task, "stage": args.stage, "role": args.role, "status": args.status,
            "revision": rev, "base": base, "files": files, "checks": checks, "evidence": args.evidence,
            "time": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
        }
        path = ledger(args.task)
        os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
        try:
            os.write(fd, (json.dumps(entry, ensure_ascii=False) + "\n").encode())
        finally:
            os.close(fd)
        print(rev)
        return 0

    latest = latest_by_stage(read_records(args.task))
    if args.action == "status":
        if not latest:
            print(f"{args.task}: 판정 기록 없음")
        for stage, record in latest.items():
            reasons = staleness(record)
            state = "보류(재검증 필요: " + "; ".join(reasons) + ")" if reasons else "유효"
            print(f"{stage}, {record['role']}, {record['status']}, {record['revision'][:19]}, {record['time']}, {state}")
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
    revisions = set()
    for stage in args.stage:
        record = latest.get(stage)
        if record is None:
            print(f"실패 {stage}: 판정 기록 없음")
            ok = False
            continue
        revisions.add(record["revision"])
        reasons = staleness(record, tree, parent)
        if record["status"] != "pass":
            reasons.insert(0, "판정이 pass가 아님")
        if reasons:
            print(f"실패 {stage}: " + "; ".join(reasons))
            ok = False
        else:
            print(f"유효 {stage}: {record['revision']}")
    if len(revisions) > 1:
        print("실패: 단계별 판정의 변경본이 서로 다르다 " + ", ".join(sorted(revisions)))
        ok = False
    if args.staged and git("write-tree").strip() != tree:
        print("실패: 대조 중 인덱스가 바뀌었다. 다시 스테이징 내용을 확인한다")
        ok = False
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
