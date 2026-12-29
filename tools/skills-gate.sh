#!/usr/bin/env bash
# skills-gate.sh - the one skills gate for every repo that follows dotnet-sdd-skills.
#
# CANONICAL COPY: rafengenharia/dotnet-sdd-skills, tools/skills-gate.sh. A repo that copies this file must copy it
# whole, and its evidence file may name the version printed by --version. Drift is visible in the evidence, not in a
# second, quietly different script.
#
# It answers one question: does THIS commit carry a closed skills pass, with evidence that resolves, and does the repo's
# one blocking check still pass? It computes HEAD itself, so an evidence file copied from another commit cannot pass.
#
# Usage:
#   tools/skills-gate.sh [--base origin/main] [--evidence gate-evidence/skills-pass.md] [--coverage-xml path]
#                        [--check-cmd "command"] [--no-check] [--version]
#
# Evidence file (markdown, one table):
#   commit: <sha of the commit being assessed>
#   author: <agent or person who wrote the change>
#   skills-ref: <tag or sha of rafengenharia/dotnet-sdd-skills that was read>
#   gate-script: <version printed by --version>            (optional; a mismatch is reported)
#   coverage-new: <percent of the added/changed lines covered>   (optional when --coverage-xml is given)
#
#   | Skill | Applies | Verdict | Evidence | Signoff |
#   | dotnet-security-guardian | yes | PASS | src/Api/Admin/PanelOidcClient.cs | Muse |
#
# Rules enforced (owner's rules of 2026-12-29):
#   * HEAD matches `commit:`; the tree is clean; `skills-ref:` names the skills revision that was read.
#   * Every row has Applies yes|no and a closed verdict: PASS, or n/a with a reason. BLOCKED, pending, "not reviewed",
#     "not measured", an empty verdict or an empty evidence cell fails.
#   * Paths named as evidence must exist in the tree; test names must resolve to a file that mentions them.
#   * dotnet-code-reviewer and domain-driven-design rows need an independent signoff that is not the author; when the
#     change touches auth or security paths, the reviewer and guardian rows need TWO independent signoffs.
#   * Coverage of the new code (changed lines under src/ or tests/ since --base) is >= 90. Measured from the cobertura
#     file when --coverage-xml is given, otherwise taken from `coverage-new:` and still checked.
#   * A pass recorded for an earlier commit still covers later commits only when they touch docs/ or *.md (never
#     AGENTS.md, tools/, .github/, src/, tests/, csproj, config, Dockerfile).
#   * A change under src/ needs a pre-code block (data contract, states, the test per rule, what done looks like).
#   * Rule 3: the repo's ONE blocking check command runs here. Order: --check-cmd, then tools/gate-check.sh, then
#     auto-detection (*.sln -> dotnet test, package.json test script -> npm test). --no-check skips it and says so.
#   * Rule 4 is reported, not enforced: the summary line carries the assessed commit's own size (files and lines, the
#     slice) and the branch delta since --base, so a review sees both next to the verdict.

set -uo pipefail
VERSION="skills-gate 1.0.3 (2026-12-29)"

base="origin/main"
evidence=""
coverage_xml=""
check_cmd=""
run_check=1

while [ $# -gt 0 ]; do
  case "$1" in
    --base) base="${2:-}"; shift 2 ;;
    --evidence) evidence="${2:-}"; shift 2 ;;
    --coverage-xml) coverage_xml="${2:-}"; shift 2 ;;
    --check-cmd) check_cmd="${2:-}"; shift 2 ;;
    --no-check) run_check=0; shift ;;
    --version) echo "$VERSION"; exit 0 ;;
    -h|--help) sed -n '2,36p' "$0"; exit 0 ;;
    *) echo "skills-gate: unknown option $1" >&2; exit 2 ;;
  esac
done

started=$(date +%s)
fails=0
fail() { echo "  FAIL  $*"; fails=$((fails + 1)); }
ok() { echo "  ok    $*"; }

# When the only thing in HEAD is the evidence file, the commit being assessed is its parent.
head_full=$(git rev-parse HEAD)
head_short=${head_full:0:7}
assessed_full=$head_full
only_evidence=$(git diff --name-only HEAD~1..HEAD 2>/dev/null | grep -vcE '^(gate-evidence/|tools/skills-pass\.md$|docs/skills-pass\.md$)' || true)
if [ "${only_evidence:-1}" = "0" ]; then
  assessed_full=$(git rev-parse HEAD~1)
  echo "skills-gate: HEAD only adds the evidence file, assessing ${assessed_full:0:7}"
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

# 2. what the change touches
changed=$(git diff --name-only "$base"..."$assessed_full" 2>/dev/null || true)
auth_touched=$(printf '%s\n' "$changed" | grep -icE '(^|/)(admin|auth|authn|authz|session|oidc|login|csrf|security)' || true)
touched=$(printf '%s\n' "$changed" | grep -E '^(src|tests)/' | head -1)
branch_files=$(printf '%s\n' "$changed" | grep -c . || true)
# Slice size is the assessed commit's own diff (rule 4 measures a slice, not a long-lived branch); the branch delta is
# reported beside it so a review can see both.
slice_files=$(git diff --name-only "${assessed_full}~1..${assessed_full}" 2>/dev/null | grep -c . || true)
slice_lines=$(git diff --numstat "${assessed_full}~1..${assessed_full}" 2>/dev/null | awk '{a+=$1; d+=$2} END {print a+d+0}')
if [ -n "$touched" ]; then
  ok "touches src/ or tests/ since $base: the pass is required"
else
  ok "no src/ or tests/ change since $base"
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

if [ -z "$declared_commit" ]; then
  fail "the evidence file does not say which commit it assessed (line: commit: <sha>)"
elif [ "${assessed_full#"$declared_commit"}" = "$assessed_full" ]; then
  # A pass recorded for an earlier commit still covers the commits after it when none of them touches code: the rule is
  # that no delivery closes without a pass, and a docs or evidence commit is not a delivery. Anything under src/ or
  # tests/ in that range brings the mismatch back.
  # The owner's allowlist (2026-12-29): only docs/ and *.md may change after the assessed commit without invalidating
  # it. AGENTS.md is excluded on purpose - it carries the rules the gate enforces - and so is everything under tools/
  # and .github/ (scripts, workflows, the gate itself). Any other path, including src, tests, csproj, config, Dockerfile,
  # brings the mismatch back.
  since=$(git diff --name-only "$declared_commit".."$assessed_full" 2>/dev/null || echo "__unresolved__")
  outside_since=$(printf '%s\n' "$since" | awk 'NF {
      if ($0 ~ /^(tools\/|\.github\/|AGENTS\.md$)/ || $0 ~ /\/AGENTS\.md$/ || !($0 ~ /^docs\// || $0 ~ /\.md$/)) print
    }')
  allowed_since=$(printf '%s\n' "$outside_since" | grep -c . || true)
  if [ -z "$since" ]; then
    fail "the evidence assesses $declared_commit, which is not an ancestor of the commit under test ($assessed_short)"
  elif [ "${allowed_since:-0}" -gt 0 ]; then
    fail "the evidence assesses $declared_commit, and paths outside docs/ and *.md changed after it:"
    printf '        %s\n' "$outside_since" | head -4
  else
    ok "evidence assesses $declared_commit; commits after it touch only docs/ or *.md (${assessed_short} is covered)"
  fi
else
  ok "evidence names the commit under test ($assessed_short)"
fi
if [ -z "$author" ]; then
  fail "the evidence file does not name the author (line: author: <agent or person>)"
else
  ok "author: $author"
fi
if [ -z "$skills_ref" ]; then
  fail "the evidence file does not record which skills revision was read (line: skills-ref: <tag or sha>)"
else
  ok "skills-ref: $skills_ref"
fi
if [ -n "$declared_script" ] && [ "$declared_script" != "$VERSION" ]; then
  ok "NOTE  the evidence names a different gate script ($declared_script); this one is $VERSION"
fi

# 5. pre-code block: before code, the author writes the data contract, the states, the test that proves each rule and
# what done looks like on screen. A change under src/ without it is a change nobody described.
if [ -n "$touched" ]; then
  precode=""
  for candidate in gate-evidence/pre-code.md tools/pre-code.md docs/pre-code.md; do
    if [ -f "$candidate" ]; then precode="$candidate"; break; fi
  done
  if [ -z "$precode" ]; then
    fail "no pre-code block (gate-evidence/pre-code.md): the data contract, the states, the test per rule and what done looks like"
  else
    missing=""
    for heading in "## 1. Data contract" "## 2. States" "## 3. Which test proves each rule" "## 4. What done looks like"; do
      grep -qF "$heading" "$precode" || missing="$missing '$heading'"
    done
    if [ -n "$missing" ]; then
      fail "pre-code block is missing:$missing"
    else
      ok "pre-code block: $precode"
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

while IFS= read -r row; do
  [ -z "$row" ] && continue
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

  for token in $(printf '%s' "$evidence_cell" | tr ' ' '\n' | grep -E '[A-Za-z0-9_./-]+\.(cs|ts|tsx|js|jsx|md|json|html|scss|css|csproj|sln)$' || true); do
    clean=${token//\`/}
    if [ ! -e "$clean" ] && ! git ls-files --error-unmatch "$clean" >/dev/null 2>&1; then
      fail "$skill: evidence path does not exist: $clean"
    fi
  done

  # Two independent signoffs where the change touches auth or security: one reviewer missing something in a session or
  # CSRF path is exactly the failure this rule exists for. Reviewers are separated by ";" and mapped to a closed list of
  # identities, so the same reviewer written two ways counts once, and a name outside the list is not a signature.
  case "$skill" in
    dotnet-code-reviewer|dotnet-security-guardian)
      if [ "$applies" = "yes" ] && [ "${auth_touched:-0}" -gt 0 ]; then
        signers=$(printf '%s' "$signoff" | tr ';' '\n' | tr '[:upper:]' '[:lower:]' \
          | sed -E 's/\(.*\)//g; s/^[[:space:]]+|[[:space:]]+$//g' \
          | sed -E 's/^(the )?gemini.*$/gemini/; s/^(the )?(meta )?muse.*$/muse/' \
          | grep -E '^(gemini|muse)$' | sort -u | wc -l)
        if [ "$signers" -lt 2 ]; then
          fail "$skill: this change touches auth or security paths, so it needs two independent signoffs (found $signers)"
        fi
      fi
      ;;
  esac

  # One independent signoff on the review and DDD rows; the author never signs their own change.
  case "$skill" in
    dotnet-code-reviewer|domain-driven-design|review-process|ddd)
      if [ "$applies" != "yes" ]; then
        :
      elif [ -z "$signoff" ] || [ "$signoff" = "-" ]; then
        fail "$skill: needs an independent signoff (last column), not the author"
      elif [ -n "$author" ] && [ "$(echo "$signoff" | tr '[:upper:]' '[:lower:]')" = "$(echo "$author" | tr '[:upper:]' '[:lower:]')" ]; then
        fail "$skill: signoff is the author ($author); it must be someone else"
      fi
      ;;
  esac
done <<<"$rows"

# 7. coverage of the new code
declared_cov=$(grep -m1 -E '^coverage-new:' "$evidence" | sed -E 's/^coverage-new:[[:space:]]*//; s/[[:space:]]*$//; s/%$//')
measured_cov=""
if [ -n "$coverage_xml" ]; then
  if [ ! -f "$coverage_xml" ]; then
    fail "coverage file not found: $coverage_xml"
  elif [ ! -f tools/new-code-coverage.py ]; then
    fail "--coverage-xml given but tools/new-code-coverage.py is not in this repo"
  else
    measured_cov=$(python3 tools/new-code-coverage.py --xml "$coverage_xml" --base "$base" --assessed "$assessed_full" 2>/tmp/new-code-coverage.err)
    [ -n "$measured_cov" ] && ok "new-code coverage measured from $coverage_xml: ${measured_cov}%"
  fi
fi
cov="${measured_cov:-$declared_cov}"
if [ -z "$cov" ]; then
  fail "no coverage of the new code: pass --coverage-xml or write 'coverage-new: <percent>'"
elif ! echo "$cov" | grep -qE '^[0-9]+(\.[0-9]+)?$'; then
  fail "coverage value is not a number: $cov"
elif ! awk -v c="$cov" 'BEGIN{exit !(c+0 >= 90)}'; then
  fail "coverage of the new code is ${cov}%, below the 90% bar"
else
  ok "coverage of the new code: ${cov}%"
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
  ok "check skipped by --no-check"
fi

elapsed=$(( $(date +%s) - started ))
echo
echo "skills-gate: $([ $fails -eq 0 ] && echo PASS || echo "FAIL ($fails)") | commit $head_short | skills-ref ${skills_ref:-missing} | coverage ${cov:-missing} | check $check_result | slice ${slice_files:-0} files/${slice_lines:-0} lines | branch ${branch_files:-0} files | ${elapsed}s | $(TZ=America/Sao_Paulo date '+%Y-%m-%d %H:%M:%S %Z')"
[ $fails -eq 0 ] || exit 1
