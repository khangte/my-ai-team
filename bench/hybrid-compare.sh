#!/usr/bin/env bash
# bench/hybrid-compare.sh — 기존 팀과 두 파인 하이브리드를 같은 과제로 교차 실행해 비교한다.
#
# 사용법: bench/hybrid-compare.sh --target <git 저장소> --task <과제 파일> --grade <채점 명령> --out <결과 디렉터리>
#             [--task-id ID] [--pairs N] [--timeout 초] [--team-conf <members.conf>] [--hybrid-conf <members.conf>] [--dry-run]
#
# - 실행마다 대상 저장소를 새로 복제하고, 비공개 tmux 서버(TMUX_TMPDIR)와 별도 say 상태 디렉터리를 쓴다. 실행 중인 팀 세션과 섞이지 않는다.
# - 쌍마다 실행 순서를 바꾼다(1쌍 team→hybrid, 2쌍 hybrid→team ...). 두 방식에 같은 과제 파일과 완료 표시 지시를 준다.
# - 채점 명령은 실행이 끝난 복제본 루트에서 bash -c로 실행한다. 숨은 테스트는 대상 저장소 밖에 둔다.
# - 성공은 완료 표시, 채점 0, 새 커밋, 추적 파일 미커밋 변경 없음, 보류 없음, 마지막 커밋의 snapshot verify 통과를 모두 만족할 때다.
#   Task ID는 --task-id나 과제 파일의 "Task ID <id>"에서 읽는다. 없으면 승인을 확인할 수 없어 성공이 아니다.
# - 소요 시간은 과제 입력부터 완료 표시 파일이 생긴 시각까지다(확인 간격과 무관).
# - 기동(setup-team.sh)은 설치된 플러그인과 스킬을 확인하고 없으면 설치한다. 처음 실행 전에 같은 구성으로 한 번 기동해 둔다.
# - 결과: <out>/results.jsonl(실행별 한 줄), <out>/summary.md(방식별 중앙값과 쌍별 비율), <out>/runs/<id>/(로그, 파인 화면, 원장).
#   같은 <out>에 다시 실행하면 이전 결과를 <out>/previous/<시각>/로 옮겨 보존한다.
# - 사용량은 lib/team-usage.py가 실행 구간(기동 시작부터 종료까지)의 이벤트 시각으로 거른다. 부모와 자식을 나눠 센다.
# 환경 변수: BENCH_SETUP_CMD(기동 명령 대체, 시험용), BENCH_POLL(완료 확인 간격 초, 기본 5).
set -euo pipefail

repo_dir="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
target="" task="" task_id="" grade="" out="" pairs=1 timeout=1800 dry=0
team_conf="$repo_dir/team/members.conf" hybrid_conf="$repo_dir/team/examples/hybrid.conf"
setup_cmd="${BENCH_SETUP_CMD:-$repo_dir/setup-team.sh}" poll="${BENCH_POLL:-5}"
die() { echo "hybrid-compare: $*" >&2; exit 2; }

while [ $# -gt 0 ]; do
    case "$1" in
        --target) target="$2"; shift 2 ;;
        --task) task="$2"; shift 2 ;;
        --task-id) task_id="$2"; shift 2 ;;
        --grade) grade="$2"; shift 2 ;;
        --out) out="$2"; shift 2 ;;
        --pairs) pairs="$2"; shift 2 ;;
        --timeout) timeout="$2"; shift 2 ;;
        --team-conf) team_conf="$2"; shift 2 ;;
        --hybrid-conf) hybrid_conf="$2"; shift 2 ;;
        --dry-run) dry=1; shift ;;
        -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
        *) die "알 수 없는 인자: $1" ;;
    esac
done
[ -n "$target" ] && [ -n "$task" ] && [ -n "$grade" ] && [ -n "$out" ] || die '--target, --task, --grade, --out은 필수다'
git -C "$target" rev-parse --verify -q HEAD > /dev/null || die "커밋이 있는 git 저장소가 아니다: $target"
[ -f "$task" ] && [ -f "$team_conf" ] && [ -f "$hybrid_conf" ] || die '과제 파일이나 구성 파일이 없다'
[[ "$pairs" =~ ^[1-9][0-9]*$ ]] && [[ "$timeout" =~ ^[1-9][0-9]*$ ]] || die '--pairs와 --timeout은 양의 정수다'
grep -q '^MODE=hybrid$' "$hybrid_conf" || die "하이브리드 구성에 MODE=hybrid가 없다: $hybrid_conf"
! grep -q '^MODE=hybrid$' "$team_conf" || die "기존 팀 구성이 하이브리드다: $team_conf"
mkdir -p "$out"; out="$(cd "$out" && pwd)"; task="$(readlink -f "$task")"
if [ "$dry" != 1 ] && { [ -e "$out/results.jsonl" ] || [ -d "$out/runs" ]; }; then
    # 이전 실행 결과는 지우지 않고 옮긴다.
    prev="$out/previous/$(date +%Y%m%dT%H%M%S)-$$"; mkdir -p "$prev"
    for f in results.jsonl summary.md environment.txt runs; do [ ! -e "$out/$f" ] || mv "$out/$f" "$prev/"; done
fi
mkdir -p "$out/runs"
[ -n "$task_id" ] || task_id="$(grep -oE 'Task ID:? [A-Za-z0-9_-][A-Za-z0-9._-]*' "$task" | head -1 | awk '{print $NF}' || true)"
task_id="${task_id%.}"
base_head="$(git -C "$target" rev-parse HEAD)"

# 실행 환경을 남긴다. 버전을 확인할 수 없으면 그 사실을 적는다.
{
    echo "repo $(git -C "$repo_dir" rev-parse --short HEAD)$(git -C "$repo_dir" diff --quiet HEAD 2>/dev/null || echo ' +uncommitted')"
    echo "target $base_head"
    echo "task-id ${task_id:-none}"
    for c in "claude --version" "codex --version" "tmux -V"; do echo "$c: $($c 2>/dev/null | head -1 || echo unavailable)"; done
    echo "team-conf $team_conf"; grep -E '^[a-z-]+\|' "$team_conf"
    echo "hybrid-conf $hybrid_conf"; grep -E '^[a-z-]+\|' "$hybrid_conf"
} > "$out/environment.txt"

run_one() {
    # 사용법: run_one <쌍 번호> <team|hybrid>
    local pair="$1" arm="$2" id="p$1-$2" dir conf proj sock session status=completed start boot_end inject end rc
    dir="$out/runs/$id" proj="$out/runs/$id/project" sock="$out/runs/$id/tmux"
    [ "$arm" = team ] && conf="$team_conf" || conf="$hybrid_conf"
    session="bench-$(date +%s)-$id"
    [ "$dry" = 1 ] || { rm -rf "$dir"; mkdir -p "$dir/state" "$sock"; chmod 700 "$sock"; }
    if [ "$dry" = 1 ]; then
        printf '%s %s %s\n' "$id" "$session" "$conf"
        return
    fi
    git clone -q --no-hardlinks "$target" "$proj"
    git -C "$proj" config user.name bench && git -C "$proj" config user.email bench@localhost
    mkdir -p "$proj/team"
    { echo "SESSION=$session"; grep -v '^SESSION=' "$conf"; } > "$proj/team/members.conf"
    printf '/team/members.conf\n' >> "$proj/.git/info/exclude"
    # 과제 원문은 복제본 밖에 두고 경로로 넘긴다(여러 줄 입력이 중간에 제출되지 않게).
    cp "$task" "$dir/task.md"
    local prompt="Read the task in $dir/task.md and complete it in $proj following your team rules. When it is finished (committed) or blocked, run exactly: touch $dir/done"
    # 비공개 tmux 서버와 say 상태. 바깥 tmux 세션($TMUX)을 상속하지 않는다.
    local -a envs=(env -u TMUX "TMUX_TMPDIR=$sock" "SAY_BUSY_DIR=$dir/state/busy" "SAY_REPORT_DIR=$dir/state/say"
        "SAY_QUEUE_DIR=$dir/state/queue")
    start="$(date +%s.%N)"
    "${envs[@]}" timeout 900 "$setup_cmd" "$proj" > "$dir/setup.log" 2>&1 < /dev/null || status=boot_failed
    boot_end="$(date +%s.%N)" inject="$boot_end"
    if [ "$status" = completed ]; then
        "${envs[@]}" tmux send-keys -t "=$session:0.0" -l "$prompt" && sleep 1 &&
            "${envs[@]}" tmux send-keys -t "=$session:0.0" Enter || status=inject_failed
        inject="$(date +%s.%N)"
    fi
    while [ "$status" = completed ] && [ ! -e "$dir/done" ]; do
        if (( $(date +%s) - ${inject%.*} >= timeout )); then status=timeout; break; fi
        "${envs[@]}" tmux has-session -t "=$session" 2> /dev/null || { status=session_lost; break; }
        sleep "$poll"
    done
    end="$(date +%s.%N)"
    "${envs[@]}" tmux list-panes -s -t "=$session" -F '#{pane_index} #{@role}' 2> /dev/null | while read -r index role; do
        echo "=== $index $role"; "${envs[@]}" tmux capture-pane -p -S -200 -t "=$session:0.$index"
    done > "$dir/panes.txt" 2>&1 || true
    "${envs[@]}" tmux kill-server 2> /dev/null || true
    rc=0; (cd "$proj" && timeout 600 bash -c "$grade") > "$dir/grade.log" 2>&1 || rc=$?
    local approvals; approvals="$(git -C "$proj" rev-parse --path-format=absolute --git-common-dir)/team-approvals"
    cp -r "$approvals" "$dir/approvals" 2> /dev/null || true
    python3 -I "$repo_dir/lib/team-usage.py" collect "$proj" "$start" "$end" > "$dir/usage.json" 2> "$dir/usage.err" || echo '{}' > "$dir/usage.json"
    python3 -I - "$id" "$pair" "$arm" "$status" "$start" "$boot_end" "$inject" "$end" "$rc" "$proj" "$base_head" "$dir" \
        "$task_id" "$repo_dir/bin/snapshot" >> "$out/results.jsonl" <<'PY'
import glob, json, os, subprocess, sys
run_id, pair, arm, status, start, boot_end, inject, end, rc, proj, base, folder, task_id, snapshot = sys.argv[1:]
def lines(pattern):
    return [json.loads(l) for f in glob.glob(pattern) for l in open(f, encoding="utf-8") if l.strip()]
def git(*args):
    return subprocess.run(["git", "-C", proj, *args], capture_output=True, text=True).stdout.strip()
events = lines(os.path.join(folder, "state", "busy", "events.jsonl"))
approvals = lines(os.path.join(folder, "approvals", "*.jsonl"))
metas = {os.path.basename(f)[:-len(".task.json")]: json.load(open(f)) for f in glob.glob(os.path.join(folder, "approvals", "*.task.json"))}
held = [m for m in metas.values() if m.get("held")]
commits = int(git("rev-list", "--count", f"{base}..HEAD") or 0)
clean = git("status", "--porcelain", "--untracked-files=no") == ""
# 승인: 과제 Task의 필수 단계(없으면 원장에 판정이 있는 단계)가 마지막 커밋과 일치해야 한다. tmux 밖에서 대조한다.
stages = (metas.get(task_id) or {}).get("required") or sorted({a["stage"] for a in approvals
                                                              if a.get("task") == task_id and not a.get("superseded")})
verify = None
if task_id and stages and commits:
    env = {k: v for k, v in os.environ.items() if k not in ("TMUX", "TMUX_PANE")}
    verify = subprocess.run([snapshot, "verify", "--task", task_id, "--commit", "HEAD", *[x for s in stages for x in ("--stage", s)]],
                            cwd=proj, env=env, capture_output=True, text=True)
    with open(os.path.join(folder, "verify.log"), "w", encoding="utf-8") as log:
        log.write(verify.stdout + verify.stderr)
approved = bool(verify and verify.returncode == 0)
done = os.path.join(folder, "done")
finish = os.path.getmtime(done) if status == "completed" and os.path.exists(done) else float(end)
ids = lambda kind: {e["id"] for e in events if e.get("event") == kind}
row = {
    "id": run_id, "pair": int(pair), "arm": arm, "status": status,
    "boot_s": round(float(boot_end) - float(start), 1), "wall_s": round(max(finish - float(inject), 0), 1),
    "success": status == "completed" and rc == "0" and commits > 0 and clean and approved and not held,
    "grade_exit": int(rc), "commits": commits, "clean": clean, "approved": approved, "task_id": task_id or None,
    "messages": len(ids("submitted")),
    "queued": len(ids("queued")),
    "failed_sends": len(ids("failed")),
    # 재전송은 원래 요청 하나당 새 메시지 하나다. 그 메시지의 여러 이벤트(queued, submitted ...)를 따로 세지 않는다.
    "retries": len({e["id"] for e in events if e.get("retry_of")}),
    "verdicts": sum(1 for a in approvals if not a.get("superseded")),
    "rejections": sum(1 for a in approvals if a.get("status") == "fail" and not a.get("superseded")),
    "late_verdicts": sum(1 for a in approvals if a.get("superseded")), "held_tasks": len(held),
    "usage": json.load(open(os.path.join(folder, "usage.json"))),
}
print(json.dumps(row, ensure_ascii=False))
PY
    echo "$id $status $(tail -1 "$out/results.jsonl" | python3 -I -c 'import json, sys; r = json.load(sys.stdin); print("wall=%ss success=%s approved=%s" % (r["wall_s"], r["success"], r["approved"]))') grade=$rc"
}

[ "$dry" = 1 ] || : > "$out/results.jsonl"
for ((p = 1; p <= pairs; p++)); do
    if (( p % 2 )); then order=(team hybrid); else order=(hybrid team); fi
    for arm in "${order[@]}"; do run_one "$p" "$arm"; done
done
[ "$dry" = 1 ] && exit 0

python3 -I - "$out/results.jsonl" > "$out/summary.md" <<'PY'
import json, statistics, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
def median(values):
    return round(statistics.median(values), 1) if values else "-"
def tokens(row, provider):
    # 부모와 자식의 합. Codex reasoning_in_output은 output 안에 이미 들어 있는 내역이라 더하지 않는다.
    usage = row["usage"].get(provider) or {}
    return sum(v for part in ("parent", "children") for k, v in (usage.get(part) or {}).items() if k != "reasoning_in_output")
print("| 방식 | 실행 | 성공 | 성공 소요 중앙값(초) | 기동 중앙값(초) | 메시지 중앙값 | 반려 합 | Claude 토큰 중앙값 | Codex 토큰 중앙값 |")
print("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
for arm in ("team", "hybrid"):
    sub = [r for r in rows if r["arm"] == arm]
    done = [r for r in sub if r["success"]]
    print(f"| {arm} | {len(sub)} | {sum(r['success'] for r in sub)} | {median([r['wall_s'] for r in done])} | "
          f"{median([r['boot_s'] for r in sub])} | {median([r['messages'] for r in sub])} | {sum(r['rejections'] for r in sub)} | "
          f"{median([tokens(r, 'claude') for r in sub])} | {median([tokens(r, 'codex') for r in sub])} |")
print("\n| 쌍 | 소요 비율 hybrid/team | 둘 다 성공 |")
print("| --- | ---: | --- |")
for pair in sorted({r["pair"] for r in rows}):
    by = {r["arm"]: r for r in rows if r["pair"] == pair}
    both = len(by) == 2 and by["team"]["success"] and by["hybrid"]["success"]
    ratio = round(by["hybrid"]["wall_s"] / by["team"]["wall_s"], 2) if both and by["team"]["wall_s"] > 0 else "-"
    print(f"| {pair} | {ratio} | {both} |")
print("\n실패한 실행도 분모에 넣는다. 성공은 채점, 새 커밋, 미커밋 변경 없음, 보류 없음, 마지막 커밋의 snapshot verify를 모두 요구한다."
      " 소요 비율은 둘 다 성공한 쌍만 낸다. 토큰은 공급자별 원본(usage)을 results.jsonl에서 확인한다.")
PY
cat "$out/summary.md"
