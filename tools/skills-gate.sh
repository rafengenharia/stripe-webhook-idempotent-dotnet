#!/usr/bin/env bash
# skills-gate.sh - the one skills gate for every repo that follows dotnet-sdd-skills.
#
# CANONICAL COPY: rafengenharia/dotnet-sdd-skills, tools/skills-gate.sh. A repo that copies this file must copy it
# whole, and its evidence file records the version printed by --version. A mismatch is a FAIL, not a note.
#
# It answers one question: does THIS commit carry a closed skills pass, with evidence that resolves, and does the repo's
# one blocking check still pass? It computes HEAD itself, so an evidence file copied from another commit cannot pass.
#
# Usage:
#   tools/skills-gate.sh [--base origin/main] [--evidence gate-evidence/skills-pass.md] [--coverage-xml path]
#                        [--check-cmd "command"] [--no-check] [--mandatory "skill skill ..."] [--version]
#
# Evidence file (markdown, one table):
#   commit: <sha of the commit being assessed, at least 7 characters>
#   author: <the identity that wrote the change, one name>
#   skills-ref: <name>@<sha or tag of rafengenharia/dotnet-sdd-skills that was read>
#   gate-script: <version printed by --version>            (must match, or the gate fails)
#   coverage-new: <percent of the added/changed lines covered>   (optional when --coverage-xml is given)
#
#   | Skill | Applies | Verdict | Evidence | Signoff |
#   | dotnet-security-guardian | yes | PASS | src/Api/Admin/PanelOidcClient.cs | Muse |
#
# Rules enforced (owner's rules of 2026-12-29, revised after the Muse review of 2026-12-29):
#   * The mandatory rows exist and are closed. Default: dotnet-code-reviewer, dotnet-security-guardian,
#     dotnet-quality-and-testing, dotnet-architecture-guardian (override with --mandatory). Omitting a row is a FAIL,
#     and when the change touches auth or security paths the reviewer and guardian rows must be Applies=yes.
#   * Every row has Applies yes|no and a closed verdict: PASS, or n/a with a reason. BLOCKED, pending, "not reviewed",
#     "not measured", an empty verdict or an empty evidence cell fails. A row that says PASS over something its own
#     evidence marks as not signed fails.
#   * Signoff is a list of identities separated by ";". Each one is normalized and compared with the author: an author
#     never signs their own change, on any row. A signoff that is prose, or a name outside the closed list
#     (gemini, muse), is not a signature. Reviewer, guardian and DDD rows need at least one independent signer; on auth
#     or security paths the reviewer and guardian rows need two.
#   * Coverage of the new code (changed lines under src/ or tests/ since --base) is >= 90. With --coverage-xml the meter
#     runs; if it fails, the gate FAILS - it never falls back to the declared number - and a declared value that differs
#     from the measured one by more than 0.05 also FAILS. Values outside 0-100 are rejected.
#   * A change under src/ needs a pre-code block: a slice line naming the commit, the four headings, a body under each,
#     and every test named in section 3 must exist in the repo.
#   * Paths named as evidence must exist in the tree; a test name named as evidence must exist too.
#   * HEAD matches `commit:`; the tree is clean; a diff that cannot be computed is a FAIL, never an empty change set.
#   * A pass recorded for an earlier commit still covers later commits only when every one of them touches docs/*.md, a
#     root-level *.md, or the two evidence files themselves (never AGENTS.md, tools/, .github/, src/, tests/).
#   * Rule 3: the repo's ONE blocking check command runs here. Order: --check-cmd, then tools/gate-check.sh, then
#     auto-detection (*.sln -> dotnet test, package.json test script -> npm test). --no-check runs the gate as PARTIAL:
#     it cannot end in PASS, and it exits 3.
#   * Rule 4 is reported, not enforced: the summary line carries the assessed commit's own size and the branch delta.

set -uo pipefail
VERSION="skills-gate 1.1.0 (2026-12-29)"
MANDATORY_DEFAULT="dotnet-code-reviewer dotnet-security-guardian dotnet-quality-and-testing dotnet-architecture-guardian"
KNOWN_SIGNERS="gemini muse"
AUTH_PATTERN='(admin|auth|authn|authz|session|oidc|login|csrf|security|proxy|cookie|token|password|secret|tenant|apikey|jwt|jwks)'

base="origin/main"
evidence=""
coverage_xml=""
check_cmd=""
mandatory="$MANDATORY_DEFAULT"
run_check=1

while [ $# -gt 0 ]; do
  case "$1" in
    --base) base="${2:-}"; shift 2 ;;
    --evidence) evidence="${2:-}"; shift 2 ;;
    --coverage-xml) coverage_xml="${2:-}"; shift 2 ;;
    --check-cmd) check_cmd="${2:-}"; shift 2 ;;
    --mandatory) mandatory="${2:-}"; shift 2 ;;
    --no-check) run_check=0; shift ;;
    --version) echo "$VERSION"; exit 0 ;;
    -h|--help) sed -n '2,44p' "$0"; exit 0 ;;
    *) echo "skills-gate: unknown option $1" >&2; exit 2 ;;
  esac
done

started=$(date +%s)
fails=0
fail() { echo "  FAIL  $*"; fails=$((fails + 1)); }
ok() { echo "  ok    $*"; }
note() { echo "  NOTE  $*"; }

# An identity, for comparing a signer with the author: lowercase, no parenthetical, no surrounding space.
normalize_identity() {
  echo "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/\(.*\)//g; s/^[[:space:]]+|[[:space:]]+$//g'
}
# The closed list a signer must belong to; anything else is prose, not a signature.
known_signer() {
  case "$1" in
    gemini*) echo gemini ;;
    muse*) echo muse ;;
    *) echo "" ;;
  esac
}

head_full=$(git rev-parse HEAD)
head_short=${head_full:0:7}
assessed_full=$head_full
only_evidence=$(git diff --name-only HEAD~1..HEAD 2>/dev/null | grep -vcE '^(gate-evidence/skills-pass\.md|gate-evidence/pre-code\.md)$' || true)
if [ "${only_evidence:-1}" = "0" ]; then
  assessed_full=$(git rev-parse HEAD~1)
  echo "skills-gate: HEAD only adds an evidence file, assessing ${assessed_full:0:7}"
fi
assessed_short=${assessed_full:0:7}
branch=$(git symbolic-ref --short -q HEAD || echo "detached")

echo "skills-gate: $head_short on $branch | $VERSION"

# 1. clean tree
dirty=$(git status --porcelain | head -5)
if [ -n "$dirty" ]; then
  fail "the tree is not clean:"
  printf '        %s\n' "$dirty"
else
  ok "clean tree"
fi

# 2. what the change touches. A base that does not resolve, or a diff that fails, is a FAIL: an empty change set would
# otherwise switch off the pre-code block and the two-signature rule without saying so.
changed=""
if ! git rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
  fail "base ref does not resolve: $base"
else
  if ! changed=$(git diff --name-only "$base"..."$assessed_full" 2>/dev/null); then
    fail "git diff against $base failed; the change set is unknown, so nothing below can be trusted"
    changed=""
  fi
fi
auth_paths=$(printf '%s\n' "$changed" | grep -iE "$AUTH_PATTERN" | head -5)
auth_touched=$(printf '%s\n' "$auth_paths" | grep -c . || true)
touched=$(printf '%s\n' "$changed" | grep -E '^(src|tests)/' | head -1)
branch_files=$(printf '%s\n' "$changed" | grep -c . || true)
slice_files=$(git diff --name-only "${assessed_full}~1..${assessed_full}" 2>/dev/null | grep -c . || true)
slice_lines=$(git diff --numstat "${assessed_full}~1..${assessed_full}" 2>/dev/null | awk '{a+=$1; d+=$2} END {print a+d+0}')
if [ -n "$touched" ]; then
  ok "touches src/ or tests/ since $base: the pass is required"
else
  ok "no src/ or tests/ change since $base"
fi
if [ "${auth_touched:-0}" -gt 0 ]; then
  ok "touches auth or security paths: $auth_paths"
fi

# 3. evidence file
if [ -z "$evidence" ]; then
  for candidate in gate-evidence/skills-pass.md tools/skills-pass.md docs/skills-pass.md; do
    if [ -f "$candidate" ]; then evidence="$candidate"; break; fi
  done
fi
if [ -z "$evidence" ] || [ ! -f "$evidence" ]; then
  fail "no skills evidence file (looked for gate-evidence/skills-pass.md, tools/skills-pass.md, docs/skills-pass.md)"
  echo
  echo "skills-gate: FAIL ($fails)"
  exit 1
fi
ok "evidence file: $evidence"

# 4. header: commit, author, skills-ref, gate-script
declared_commit=$(grep -m1 -E '^commit:' "$evidence" | sed -E 's/^commit:[[:space:]]*//; s/[[:space:]].*$//')
author=$(grep -m1 -E '^author:' "$evidence" | sed -E 's/^author:[[:space:]]*//; s/[[:space:]]*$//')
skills_ref=$(grep -m1 -E '^skills-ref:' "$evidence" | sed -E 's/^skills-ref:[[:space:]]*//; s/[[:space:]]*$//')
declared_script=$(grep -m1 -E '^gate-script:' "$evidence" | sed -E 's/^gate-script:[[:space:]]*//; s/[[:space:]]*$//')

author_id=$(normalize_identity "$author")
if [ -z "$declared_commit" ]; then
  fail "the evidence file does not say which commit it assessed (line: commit: <sha>)"
elif ! printf '%s' "$declared_commit" | grep -qE '^[0-9a-f]{7,40}$'; then
  fail "the commit line is not a sha of at least 7 characters: $declared_commit"
elif ! resolved=$(git rev-parse --verify --quiet "${declared_commit}^{commit}"); then
  fail "the commit named in the evidence does not resolve in this repo: $declared_commit"
else
  declared_commit=$resolved
  if [ "${assessed_full#"$declared_commit"}" = "$assessed_full" ]; then
    # A pass recorded for an earlier commit covers later commits only when they touch docs or a root-level markdown
    # file. AGENTS.md carries the rules themselves, and tools/ and .github/ hold the gate and the workflows, so none of
    # them may slip through.
    since=$(git diff --name-only "$declared_commit".."$assessed_full" 2>/dev/null || echo "__unresolved__")
    outside_since=$(printf '%s\n' "$since" | awk 'NF {
        if ($0 == "gate-evidence/skills-pass.md" || $0 == "gate-evidence/pre-code.md") next
        if ($0 ~ /^(tools\/|\.github\/|AGENTS\.md$)/ || $0 ~ /\/AGENTS\.md$/ || $0 ~ /^(src|tests)\// ||
            !($0 ~ /^docs\/.*\.md$/ || $0 ~ /^[^\/]+\.md$/)) print
      }')
    if [ -z "$since" ] || [ "$since" = "__unresolved__" ]; then
      fail "the evidence assesses $declared_commit, which is not an ancestor of the commit under test ($assessed_short)"
    elif [ -n "$outside_since" ]; then
      fail "the evidence assesses ${declared_commit:0:7}, and paths outside docs/*.md or a root-level *.md changed after it:"
      printf '        %s\n' "$outside_since" | head -4
    else
      ok "evidence assesses ${declared_commit:0:7}; commits after it touch only docs/*.md or a root-level *.md"
    fi
  else
    ok "evidence names the commit under test ($assessed_short)"
  fi
fi

if [ -z "$author_id" ]; then
  fail "the evidence file does not name the author (line: author: <one identity>)"
elif ! printf '%s' "$author_id" | grep -qE '^[a-z0-9._-]+$'; then
  fail "the author is not a single identity ('$author'); the signer comparison needs one name"
else
  ok "author: $author_id"
fi

if [ -z "$skills_ref" ]; then
  fail "the evidence file does not record which skills revision was read (line: skills-ref: <name>@<sha or tag>)"
elif ! printf '%s' "$skills_ref" | grep -qE '^[A-Za-z0-9._/-]+@[0-9a-f]{7,40}'; then
  fail "skills-ref is not <name>@<sha or tag>: $skills_ref"
else
  ok "skills-ref: $skills_ref"
fi

if [ -n "$declared_script" ] && [ "$declared_script" != "$VERSION" ]; then
  fail "the evidence was written for a different gate script ($declared_script); this one is $VERSION"
elif [ -n "$declared_script" ]; then
  ok "gate-script: $declared_script"
else
  note "the evidence does not record the gate script version (line: gate-script: <version>)"
fi

# 5. pre-code block: before code, the author writes the slice, the data contract, the states, the test that proves each
# rule and what done looks like on screen. A change under src/ without it is a change nobody described.
if [ -n "$touched" ]; then
  precode=""
  for candidate in gate-evidence/pre-code.md tools/pre-code.md docs/pre-code.md; do
    if [ -f "$candidate" ]; then precode="$candidate"; break; fi
  done
  if [ -z "$precode" ]; then
    fail "no pre-code block (gate-evidence/pre-code.md): the data contract, the states, the test per rule and what done looks like"
  else
    slice_line=$(grep -m1 -E '^(slice|commit):' "$precode" | sed -E 's/^[a-z]+:[[:space:]]*//; s/[[:space:]]*$//')
    if [ -z "$slice_line" ]; then
      fail "the pre-code block does not name the slice it describes (line: slice: <commit or slice name>)"
    else
      ok "pre-code block names its slice: $slice_line"
    fi
    missing=""
    for heading in "## 1. Data contract" "## 2. States" "## 3. Which test proves each rule" "## 4. What done looks like"; do
      grep -qF "$heading" "$precode" || missing="$missing '$heading'"
    done
    if [ -n "$missing" ]; then
      fail "pre-code block is missing:$missing"
    else
      # Each heading must carry a body: a heading with nothing under it describes nothing.
      empty_sections=$(awk '
        /^## / { if (section != "" && body == 0) print section; section = $0; body = 0; next }
        /^[[:space:]]*$/ { next }
        { if (section != "") body++ }
        END { if (section != "" && body == 0) print section }
      ' "$precode")
      if [ -n "$empty_sections" ]; then
        fail "pre-code sections with no body: $(printf '%s' "$empty_sections" | tr '\n' ' ')"
      else
        ok "pre-code block: $precode (four headings, each with a body)"
      fi
      # Every test named in section 3 must exist in the repo: a pre-code block that points at tests nobody wrote is a
      # description of work that did not happen.
      missing_tests=""
      for name in $(awk '/^## 3\./ {in3=1; next} /^## / {in3=0} in3' "$precode" | grep -oE '`[A-Za-z_][A-Za-z0-9_]{6,}`' | tr -d '`' | sort -u); do
        git grep -qF -- "$name" -- '*.cs' '*.ts' '*.tsx' 2>/dev/null || missing_tests="$missing_tests $name"
      done
      if [ -n "$missing_tests" ]; then
        fail "pre-code section 3 names tests that do not exist:$missing_tests"
      else
        ok "every test named in pre-code section 3 exists"
      fi
    fi
  fi
fi

# 6. rows
rows=$(grep -E '^\|[[:space:]]*[A-Za-z]' "$evidence" | grep -v -E '^\|[[:space:]]*Skill[[:space:]]*\|' || true)
row_count=$(printf '%s\n' "$rows" | grep -c . || true)
if [ "${row_count:-0}" -lt 1 ]; then
  fail "no skill rows found in $evidence"
else
  ok "$row_count skill rows"
fi

# The mandatory rows: omitting one, or closing it as n/a, is how a gate quietly stops asking.
for required in $mandatory; do
  if ! printf '%s\n' "$rows" | grep -qE "^\|[[:space:]]*${required}[[:space:]]*\|"; then
    fail "mandatory row missing: $required"
  fi
done

while IFS= read -r row; do
  [ -z "$row" ] && continue
  columns=$(printf '%s' "$row" | awk -F'|' '{print NF-2}')
  if [ "$columns" -ne 5 ]; then
    fail "a row has $columns columns instead of 5 (a '|' inside a cell shifts the signoff): $(printf '%s' "$row" | cut -c1-60)"
    continue
  fi
  IFS='|' read -r _ skill applies verdict evidence_cell signoff _rest <<<"$row"
  skill=$(echo "$skill" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')
  applies=$(echo "$applies" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g' | tr '[:upper:]' '[:lower:]')
  verdict=$(echo "$verdict" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')
  evidence_cell=$(echo "$evidence_cell" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')
  signoff=$(echo "${signoff:-}" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')
  verdict_lc=$(echo "$verdict" | tr '[:upper:]' '[:lower:]')

  case "$applies" in
    yes|no) ;;
    *) fail "$skill: Applies must be yes or no (found '$applies')"; continue ;;
  esac
  case "$verdict_lc" in
    pass|n/a|na) ;;
    blocked) fail "$skill: BLOCKED is not a closed pass"; continue ;;
    pending*|"not reviewed"|"not measured"|"") fail "$skill: no closed verdict ('$verdict')"; continue ;;
    *) fail "$skill: unknown verdict '$verdict' (PASS, or n/a with a reason)"; continue ;;
  esac
  if [ "$applies" = "yes" ] && [ "$verdict_lc" != "pass" ]; then
    fail "$skill: applies, so the verdict must be PASS (found '$verdict')"
  fi
  if [ "$applies" = "no" ] && [ "$verdict_lc" = "pass" ]; then
    fail "$skill: marked n/a for applies but PASS for verdict"
  fi
  if [ -z "$evidence_cell" ] || [ "$evidence_cell" = "-" ]; then
    fail "$skill: no evidence given"
  fi

  # A PASS whose own evidence says something was not signed is a PASS over unreviewed code.
  if [ "$verdict_lc" = "pass" ] && printf '%s' "$evidence_cell" | grep -qiE 'not signed|not reviewed|unreviewed|not verified|second signature still missing'; then
    fail "$skill: the row says PASS while its evidence says part of it was not signed or not reviewed"
  fi

  # Paths named as evidence must exist; test names named as evidence must resolve.
  for token in $(printf '%s' "$evidence_cell" | tr ' ' '\n' | grep -E '[A-Za-z0-9_./-]+\.(cs|ts|tsx|js|jsx|md|json|html|scss|css|csproj|sln)$' || true); do
    clean=${token//\`/}
    if [ ! -e "$clean" ] && ! git ls-files --error-unmatch "$clean" >/dev/null 2>&1; then
      fail "$skill: evidence path does not exist: $clean"
    fi
  done
  for token in $(printf '%s' "$evidence_cell" | grep -oE '`[A-Za-z_][A-Za-z0-9_]{6,}`' | tr -d '`' | sort -u); do
    git grep -qF -- "$token" -- '*.cs' '*.ts' '*.tsx' 2>/dev/null || fail "$skill: evidence names a test that does not exist: $token"
  done

  # Signatures. Each one is normalized, must belong to the closed list, and may never be the author.
  signers=""
  signer_author_hit=""
  prose=""
  IFS=';' read -r -a parts <<<"$signoff"
  for part in "${parts[@]:-}"; do
    normalized=$(normalize_identity "$part")
    [ -z "$normalized" ] && continue
    [ "$normalized" = "-" ] && continue
    known=$(known_signer "$normalized")
    if [ -z "$known" ]; then
      prose="$prose '$normalized'"
      continue
    fi
    if [ -n "$author_id" ] && [ "$known" = "$author_id" ]; then
      signer_author_hit=$known
    fi
    case " $signers " in *" $known "*) ;; *) signers="$signers $known" ;; esac
  done
  signer_count=$(printf '%s\n' $signers | grep -c . || true)

  if [ -n "$prose" ]; then
    fail "$skill: signoff contains names that are not a known signer:$prose (known: $KNOWN_SIGNERS)"
  fi
  if [ -n "$signer_author_hit" ]; then
    fail "$skill: the author ($author_id) signed their own change"
  fi

  case "$skill" in
    dotnet-code-reviewer|dotnet-security-guardian)
      if [ "$applies" = "yes" ] && [ "${auth_touched:-0}" -gt 0 ]; then
        if [ "$signer_count" -lt 2 ]; then
          fail "$skill: this change touches auth or security paths, so it needs two independent signoffs (found $signer_count)"
        fi
      elif [ "$applies" = "yes" ] && [ "$signer_count" -lt 1 ]; then
        fail "$skill: needs an independent signoff (found 0)"
      fi
      ;;
    dotnet-code-reviewer|domain-driven-design|review-process|ddd)
      if [ "$applies" = "yes" ] && [ "$signer_count" -lt 1 ]; then
        fail "$skill: needs an independent signoff (found 0)"
      fi
      ;;
  esac
done <<<"$rows"

# 6b. when the change touches auth or security, the reviewer and the guardian must be rows that apply
if [ "${auth_touched:-0}" -gt 0 ]; then
  for required in dotnet-code-reviewer dotnet-security-guardian; do
    applies_for=$(printf '%s\n' "$rows" | grep -E "^\|[[:space:]]*${required}[[:space:]]*\|" | head -1 | awk -F'|' '{gsub(/^[ \t]+|[ \t]+$/,"",$3); print tolower($3)}')
    if [ -n "$applies_for" ] && [ "$applies_for" != "yes" ]; then
      fail "$required: this change touches auth or security paths, so the row must be Applies=yes (found '$applies_for')"
    fi
  done
fi

# 7. coverage of the new code
declared_cov=$(grep -m1 -E '^coverage-new:' "$evidence" | sed -E 's/^coverage-new:[[:space:]]*//; s/[[:space:]]*$//; s/%$//')
measured_cov=""
meter_failed=0
if [ -n "$coverage_xml" ]; then
  if [ ! -f "$coverage_xml" ]; then
    fail "coverage file not found: $coverage_xml"
  elif [ ! -f tools/new-code-coverage.py ]; then
    fail "--coverage-xml given but tools/new-code-coverage.py is not in this repo"
  else
    measured_cov=$(python3 tools/new-code-coverage.py --xml "$coverage_xml" --base "$base" --assessed "$assessed_full" 2>/tmp/new-code-coverage.err)
    meter_exit=$?
    if [ "$meter_exit" -ne 0 ] || [ -z "$measured_cov" ]; then
      fail "the coverage meter failed (exit $meter_exit); the declared number is not used in its place"
      meter_failed=1
      sed -n '1,3p' /tmp/new-code-coverage.err 2>/dev/null | sed 's/^/        /'
      measured_cov=""
    else
      ok "new-code coverage measured from $coverage_xml: ${measured_cov}%"
    fi
  fi
fi
cov="${measured_cov:-$declared_cov}"
if [ -z "$cov" ]; then
  fail "no coverage of the new code: pass --coverage-xml or write 'coverage-new: <percent>'"
elif ! printf '%s' "$cov" | grep -qE '^[0-9]+(\.[0-9]+)?$'; then
  fail "coverage value is not a number: $cov"
elif ! awk -v c="$cov" 'BEGIN{exit !(c+0 >= 0 && c+0 <= 100)}'; then
  fail "coverage value is outside 0-100: $cov"
elif ! awk -v c="$cov" 'BEGIN{exit !(c+0 >= 90)}'; then
  fail "coverage of the new code is ${cov}%, below the 90% bar"
elif [ "$meter_failed" -eq 0 ]; then
  if [ -n "$measured_cov" ]; then
    ok "coverage of the new code: ${cov}% (measured)"
  else
    ok "coverage of the new code: ${cov}% (declared, not measured)"
  fi
fi
if [ -n "$measured_cov" ] && [ -n "$declared_cov" ] && ! awk -v d="$declared_cov" -v m="$measured_cov" 'BEGIN{diff=d-m; if (diff<0) diff=-diff; exit !(diff <= 0.05)}'; then
  fail "the declared coverage ($declared_cov) does not match the measured one ($measured_cov)"
fi
if [ -z "$measured_cov" ] && [ -n "$declared_cov" ] && [ "$meter_failed" -eq 0 ]; then
  note "coverage comes from the evidence file, not from a measurement"
fi

# 8. the repo's one blocking check (rule 3: valid as CI while Actions is off)
check_result="not run"
if [ "$run_check" -eq 1 ]; then
  if [ -z "$check_cmd" ] && [ -f tools/gate-check.sh ]; then
    check_cmd="bash tools/gate-check.sh"
  fi
  if [ -z "$check_cmd" ]; then
    if ls ./*.sln >/dev/null 2>&1; then
      check_cmd="dotnet test --nologo -v q"
    elif [ -f package.json ] && grep -q '"test"' package.json; then
      check_cmd="npm test --silent"
    fi
  fi
  if [ -z "$check_cmd" ]; then
    fail "no blocking check command: pass --check-cmd, add tools/gate-check.sh, or use --no-check to say it was skipped"
    check_result="missing"
  else
    echo "skills-gate: check: $check_cmd"
    if bash -c "$check_cmd" 2>&1 | tail -25; then
      check_result="pass"
      ok "check passed: $check_cmd"
    else
      check_result="fail"
      fail "check failed: $check_cmd"
    fi
  fi
else
  check_result="skipped (--no-check)"
  note "check skipped by --no-check: this run cannot end in PASS"
fi

elapsed=$(( $(date +%s) - started ))
if [ $fails -gt 0 ]; then
  verdict_line="FAIL ($fails)"
  exit_code=1
elif [ "$run_check" -eq 0 ]; then
  verdict_line="PARTIAL (the blocking check did not run)"
  exit_code=3
else
  verdict_line="PASS"
  exit_code=0
fi
echo
echo "skills-gate: $verdict_line | commit $head_short | skills-ref ${skills_ref:-missing} | coverage ${cov:-missing} | check $check_result | slice ${slice_files:-0} files/${slice_lines:-0} lines | branch ${branch_files:-0} files | ${elapsed}s | $(TZ=America/Sao_Paulo date '+%Y-%m-%d %H:%M:%S %Z')"
exit $exit_code
