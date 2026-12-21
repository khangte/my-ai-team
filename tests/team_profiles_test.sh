#!/usr/bin/env bash
# 작업 유형별 팀 구성 예시(team/examples/*.conf)가 기존 로더에서 계약대로 해석되는지 검증한다.
# 설치·기동·tmux를 호출하지 않는다. 저장소 team/members.conf는 읽기만 하고 체크섬으로 보존을 확인한다.
set -euo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
ex="$repo_dir/team/examples"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
before="$(sha256sum "$repo_dir/team/members.conf")"

parse() {
    # 파일 하나를 로더로 읽어 "세션;역할;공급자;모델;강도" 한 줄로 출력한다(배열은 공백 구분).
    bash -c 'source "$1/lib/setup-common.sh" && load_team_members "$2" >/dev/null &&
        printf "%s;%s;%s;%s;%s\n" "$SESSION" "${MEMBER_NAMES[*]}" "${MEMBER_AGENTS[*]}" \
            "${SPEC_MEMBER_MODELS[*]}" "${SPEC_MEMBER_REASONING_EFFORTS[*]}"' _ "$repo_dir" "$1"
}
field() { cut -d';' -f"$1" <<< "$2"; }

# 역할별 공통 모델·강도 계약.
model_of() { case "$1" in team-lead) echo claude-sonnet-5-5 ;; architect|code-reviewer) echo gpt-6.2-sol ;; backend-developer) echo claude-opus-5-5 ;; esac; }
effort_of() { case "$1" in team-lead|architect) echo high ;; *) echo medium ;; esac; }

# ── 1. 예시별 세션·파인 순서·모델·강도 ──
check_example() {
    # 사용법: check_example <이름> <역할 순서>
    local name="$1" roles="$2" got want_models="" want_efforts="" want_agents="" r
    [ -f "$ex/$name.conf" ] || fail "예시 없음: team/examples/$name.conf"
    got="$(parse "$ex/$name.conf")" || fail "로더가 거부: $name"
    for r in $roles; do
        want_models+="$(model_of "$r") "; want_efforts+="$(effort_of "$r") "
        case "$(model_of "$r")" in claude-*) want_agents+="claude " ;; *) want_agents+="codex " ;; esac
    done
    [ "$got" = "team-example-$name;$roles;${want_agents% };${want_models% };${want_efforts% }" ] \
        || fail "$name 해석 결과: $got"
}
check_example small-change "team-lead backend-developer code-reviewer"
check_example read-only "team-lead backend-developer"
check_example planned-change "team-lead architect backend-developer code-reviewer"
# interview-prep은 구성 비교 대상이 아니라 역할 계약 밖의 모델을 쓴다. team-lead가 첫 행이고, doc-verifier와 tech-writer의 공급자가 달라야 한다.
[ "$(parse "$ex/interview-prep.conf")" = "team-example-interview-prep;team-lead tech-writer doc-verifier;claude claude codex;claude-sonnet-5-5 claude-opus-5-5 gpt-6.2-sol;high high medium" ] \
    || fail "interview-prep 해석 결과: $(parse "$ex/interview-prep.conf")"

# 세션명은 비어 있지 않고 예시끼리 다르며, 한 예시 안에서 역할이 겹치지 않는다.
sessions=""
for f in "$ex"/*.conf; do
    got="$(parse "$f")"
    [ -n "$(field 1 "$got")" ] || fail "빈 SESSION: $f"
    sessions+="$(field 1 "$got")"$'\n'
    [ -z "$(tr ' ' '\n' <<< "$(field 2 "$got")" | sort | uniq -d)" ] || fail "중복 역할: $f"
done
[ "$(printf '%s' "$sessions" | sort | uniq -d)" = "" ] || fail "예시 세션명 중복"
[ "$(ls "$ex"/*.conf | wc -l)" -eq 5 ] || fail "예시 수가 계약과 다름"

# ── 2. 프로젝트 우선 선택과 공급자 요구값 (임시 기본 설정·임시 프로젝트) ──
fake_repo="$test_dir/repo"; mkdir -p "$fake_repo/team"
printf 'SESSION=default-only\nteam-lead|claude-sonnet-5-5|high\n' > "$fake_repo/team/members.conf"
default_sum="$(sha256sum "$fake_repo/team/members.conf")"
load_project() {
    # 예시를 새 임시 프로젝트의 team/members.conf로 두고 setup_load_team 결과를 출력한다.
    local project="$test_dir/proj-$1"
    mkdir -p "$project/team"; cp "$ex/$1.conf" "$project/team/members.conf"
    (cd "$test_dir" && env -u PROJECT_DIR SCRIPT_DIR="$fake_repo" PROJECT_ARG="$project" bash -c \
        'source "$1/lib/setup-common.sh" && setup_load_team >/dev/null && echo "$SESSION $NEED_CLAUDE $NEED_CODEX"' _ "$repo_dir")
}
[ "$(load_project read-only)" = "team-example-read-only true false" ] || fail "read-only 공급자/우선: $(load_project read-only)"
[ "$(load_project small-change)" = "team-example-small-change true true" ] || fail "small-change 공급자/우선"
[ "$(load_project planned-change)" = "team-example-planned-change true true" ] || fail "planned-change 공급자/우선"
[ "$(load_project interview-prep)" = "team-example-interview-prep true true" ] || fail "interview-prep 공급자/우선"
# 프로젝트 파일이 없으면 기본 설정을 읽는다(우선 규칙의 반대쪽).
mkdir -p "$test_dir/proj-none"
[ "$(cd "$test_dir" && SCRIPT_DIR="$fake_repo" PROJECT_ARG="$test_dir/proj-none" bash -c \
    'source "$1/lib/setup-common.sh" && setup_load_team >/dev/null && echo "$SESSION"' _ "$repo_dir")" = default-only ] \
    || fail "프로젝트 설정이 없을 때 기본값을 읽지 않음"
[ "$(sha256sum "$fake_repo/team/members.conf")" = "$default_sum" ] || fail "기본 설정이 바뀜"

# 독립 리뷰가 필요한 구성(수정·설계)은 작성자와 다른 code-reviewer 역할을 갖는다.
for name in small-change planned-change; do
    grep -qx 'code-reviewer|gpt-6.2-sol|medium' "$ex/$name.conf" || fail "$name에 독립 code-reviewer 없음"
done

# ── 3. 한 요인 비교 입력 ──
# 모델 비교: 3역할 예시에서 backend-developer 모델 한 줄만 바꾼 사본은 모델 배열의 backend-developer 항목만 달라야 한다.
sed 's/^backend-developer|claude-opus-5-5|medium$/backend-developer|claude-sonnet-5-5|medium/' "$ex/small-change.conf" > "$test_dir/variant.conf"
base="$(parse "$ex/small-change.conf")"; variant="$(parse "$test_dir/variant.conf")"
[ "$(diff <(tr ';' '\n' <<< "$base") <(tr ';' '\n' <<< "$variant") | grep -c '^[<>]')" -eq 2 ] || fail "모델 사본에서 모델 외 항목이 바뀜"
[ "$(field 4 "$variant")" = "claude-sonnet-5-5 claude-sonnet-5-5 gpt-6.2-sol" ] || fail "모델 사본 모델 배열: $(field 4 "$variant")"
for i in 1 2 3 5; do [ "$(field "$i" "$base")" = "$(field "$i" "$variant")" ] || fail "모델 사본 필드 $i 변경"; done
# 구성 비교: 3역할·2역할 예시의 각 역할 행은 4역할 기준의 같은 역할 행과 같다.
for name in small-change read-only; do
    while IFS= read -r row; do
        grep -qxF "$row" "$ex/planned-change.conf" || fail "$name 행이 4역할 기준과 다름: $row"
    done < <(grep -E '^[a-z-]+\|' "$ex/$name.conf")
done

[ "$(sha256sum "$repo_dir/team/members.conf")" = "$before" ] || fail "저장소 team/members.conf가 바뀜"

# team-lead는 필수이며 첫 행에만 둘 수 있다. 어기면 기동 전에 거부한다.
lead_proj="$(mktemp -d)"; mkdir "$lead_proj/team"
for conf in 'tech-writer|claude-opus-5-5|high' 'tech-writer|claude-opus-5-5|high\nteam-lead|claude-sonnet-5-5|high'; do
    printf "SESSION=t\n$conf\n" > "$lead_proj/team/members.conf"
    out="$(bash "$repo_dir/setup-team.sh" "$lead_proj" 2>&1)" && fail "team-lead 규칙 위반 팀이 기동됨: $conf"
    grep -q 'team-lead는 필수' <<< "$out" || fail "team-lead 규칙 거부 메시지 없음: $conf"
done
# 개명 전 역할 이름은 거부하고 새 이름을 알려 준다. 남은 옛 지침 파일은 새 이름으로 옮기라고 경고한다.
printf 'SESSION=t\nteam-lead|claude-sonnet-5-5|high\nuiux|gpt-6.2-sol|medium\n' > "$lead_proj/team/members.conf"
mkdir "$lead_proj/team/roles"; touch "$lead_proj/team/roles/lead.md"
out="$(bash "$repo_dir/setup-team.sh" "$lead_proj" 2>&1)" && fail "옛 역할 이름 팀이 기동됨"
grep -q 'uiux→uiux-designer' <<< "$out" || fail "옛 역할 이름 안내 없음: $out"
grep -q 'team/roles/lead.md은 더 이상 읽지 않습니다. team/roles/team-lead.md' <<< "$out" || fail "옛 지침 파일 경고 없음: $out"
rm -rf "$lead_proj"
# 하이브리드 예시: MODE=hybrid는 Claude team-lead와 Codex code-reviewer 두 줄만 이 순서로 허용한다. 기본은 six다.
mode_of() { bash -c 'source "$1/lib/setup-common.sh" && load_team_members "$2" >/dev/null 2>&1 && printf "%s;%s" "$TEAM_MODE" "${MEMBER_NAMES[*]}"' _ "$repo_dir" "$1"; }
[ "$(mode_of "$ex/hybrid.conf")" = "hybrid;team-lead code-reviewer" ] || fail "hybrid 예시 해석: $(mode_of "$ex/hybrid.conf")"
[ "$(mode_of "$repo_dir/team/members.conf")" = "six;team-lead architect uiux-designer frontend-developer backend-developer code-reviewer" ] \
    || fail "기본 구성이 6인 six가 아님: $(mode_of "$repo_dir/team/members.conf")"
for bad in 'MODE=hybrid\nteam-lead|claude-sonnet-5-5|high\ncode-reviewer|gpt-6.2-sol|medium\nbackend-developer|claude-opus-5-5|medium' \
           'MODE=hybrid\nteam-lead|claude-sonnet-5-5|high\ncode-reviewer|claude-opus-5-5|medium' \
           'MODE=hybrid\ncode-reviewer|gpt-6.2-sol|medium\nteam-lead|claude-sonnet-5-5|high' \
           'MODE=pair\nteam-lead|claude-sonnet-5-5|high'; do
    printf "SESSION=t\n$bad\n" > "$test_dir/bad.conf"
    ! mode_of "$test_dir/bad.conf" >/dev/null || fail "잘못된 하이브리드 구성을 받아들임: $bad"
done

echo "PASS: team_profiles_test"
