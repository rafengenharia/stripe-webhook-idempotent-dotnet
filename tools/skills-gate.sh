#!/usr/bin/env bash
# skills-gate.sh - the local skills gate for this repo.
#
# The full version of this script lives in rafengenharia/ajudith-dotnet (tools/skills-gate.sh) and is the reference.
# This one carries the same rules without the coverage-from-cobertura step, because this repo has no .NET coverage run:
# the coverage of the new code is declared in the evidence file and still checked against the 90% bar.
#
# Usage: bash tools/skills-gate.sh [--base origin/main] [--evidence gate-evidence/skills-pass.md]
#
# Rules: HEAD matches `commit:` in the evidence; clean tree; `skills-ref:` names the skills revision read; every row has
# a closed verdict (PASS, or n/a with a reason - BLOCKED, pending, "not reviewed" and empty all fail); evidence paths
# exist; an independent signoff that is not the author on the review and DDD rows; two independent signoffs on those
# rows when the change touches auth or security; coverage of the new code >= 90; a change under src/ has a pre-code
# block with the four items.

set -uo pipefail

base="origin/main"
evidence=""
while [ $# -gt 0 ]; do
  case "$1" in
    --base) base="${2:-}"; shift 2 ;;
    --evidence) evidence="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "skills-gate: unknown option $1" >&2; exit 2 ;;
  esac
done

# When HEAD only adds the evidence file, the commit being assessed is its parent.
head_full=$(git rev-parse HEAD); head_short=${head_full:0:7}
assessed_full=$head_full
only_evidence=$(git diff --name-only HEAD~1..HEAD 2>/dev/null | grep -vcE '^(gate-evidence/|tools/skills-pass\.md$|docs/skills-pass\.md$)' || true)
if [ "${only_evidence:-1}" = "0" ]; then assessed_full=$(git rev-parse HEAD~1); echo "skills-gate: HEAD only adds the evidence file, assessing ${assessed_full:0:7}"; fi
fails=0
fail() { echo "  FAIL  $*"; fails=$((fails + 1)); }
ok() { echo "  ok    $*"; }

echo "skills-gate: $head_short on $(git symbolic-ref --short -q HEAD || echo detached)"

dirty=$(git status --porcelain | head -5)
if [ -n "$dirty" ]; then fail "the tree is not clean:"; printf '        %s\n' "$dirty"; else ok "clean tree"; fi

auth_touched=$(git diff --name-only "$base"...HEAD 2>/dev/null | grep -icE '(^|/)(admin|auth|authn|authz|session|oidc|login|csrf|security)' || true)
touched=$(git diff --name-only "$base"...HEAD -- src 2>/dev/null | head -1)

if [ -z "$evidence" ]; then
  for candidate in gate-evidence/skills-pass.md tools/skills-pass.md docs/skills-pass.md; do
    if [ -f "$candidate" ]; then evidence="$candidate"; break; fi
  done
fi
if [ -z "$evidence" ] || [ ! -f "$evidence" ]; then
  fail "no skills evidence file (gate-evidence/skills-pass.md)"
  echo; echo "skills-gate: FAIL ($fails)"; exit 1
fi
ok "evidence file: $evidence"

declared=$(grep -m1 -E '^commit:' "$evidence" | sed -E 's/^commit:[[:space:]]*//; s/[[:space:]].*$//')
author=$(grep -m1 -E '^author:' "$evidence" | sed -E 's/^author:[[:space:]]*//; s/[[:space:]]*$//')
skills_ref=$(grep -m1 -E '^skills-ref:' "$evidence" | sed -E 's/^skills-ref:[[:space:]]*//; s/[[:space:]]*$//')

if [ -z "$declared" ]; then fail "the evidence does not name the commit it assessed"
elif [ "${assessed_full#"$declared"}" = "$assessed_full" ]; then fail "the evidence assesses $declared, not the commit under test (${assessed_full:0:7})"
else ok "evidence names the commit under test (${assessed_full:0:7})"; fi
[ -n "$author" ] && ok "author: $author" || fail "the evidence does not name the author"
[ -n "$skills_ref" ] && ok "skills-ref: $skills_ref" || fail "the evidence does not record the skills revision read"

if [ -n "$touched" ]; then
  precode=""
  for candidate in gate-evidence/pre-code.md tools/pre-code.md docs/pre-code.md; do
    if [ -f "$candidate" ]; then precode="$candidate"; break; fi
  done
  if [ -z "$precode" ]; then fail "no pre-code block (gate-evidence/pre-code.md)"
  else
    missing=""
    for heading in "## 1. Data contract" "## 2. States" "## 3. Which test proves each rule" "## 4. What done looks like"; do
      grep -qF "$heading" "$precode" || missing="$missing '$heading'"
    done
    if [ -n "$missing" ]; then fail "pre-code block is missing:$missing"; else ok "pre-code block: $precode"; fi
  fi
fi

rows=$(grep -E '^\|[[:space:]]*[A-Za-z]' "$evidence" | grep -v -E '^\|[[:space:]]*Skill[[:space:]]*\|' || true)
count=$(printf '%s\n' "$rows" | grep -c . || true)
if [ "${count:-0}" -lt 1 ]; then fail "no skill rows in $evidence"; else ok "$count skill rows"; fi

while IFS= read -r row; do
  [ -z "$row" ] && continue
  IFS='|' read -r _ skill applies verdict cell signoff _rest <<<"$row"
  trim() { echo "$1" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g'; }
  skill=$(trim "$skill"); applies=$(trim "$applies" | tr '[:upper:]' '[:lower:]')
  verdict=$(trim "$verdict"); cell=$(trim "$cell"); signoff=$(trim "${signoff:-}")
  vlc=$(echo "$verdict" | tr '[:upper:]' '[:lower:]')

  case "$applies" in yes|no) ;; *) fail "$skill: Applies must be yes or no"; continue ;; esac
  case "$vlc" in
    pass|n/a|na) ;;
    blocked) fail "$skill: BLOCKED is not a closed pass"; continue ;;
    pending*|"not reviewed"|"not measured"|"") fail "$skill: no closed verdict ('$verdict')"; continue ;;
    *) fail "$skill: unknown verdict '$verdict'"; continue ;;
  esac
  [ "$applies" = yes ] && [ "$vlc" != pass ] && fail "$skill: applies, so the verdict must be PASS"
  { [ -z "$cell" ] || [ "$cell" = "-" ]; } && fail "$skill: no evidence given"

  for token in $(printf '%s' "$cell" | tr ' ' '\n' | grep -E '[A-Za-z0-9_./-]+\.(cs|ts|tsx|md|json|html|scss|csproj)$' || true); do
    clean=${token//\`/}
    { [ -e "$clean" ] || git ls-files --error-unmatch "$clean" >/dev/null 2>&1; } || fail "$skill: evidence path does not exist: $clean"
  done

  case "$skill" in
    dotnet-code-reviewer|dotnet-security-guardian)
      if [ "$applies" = yes ] && [ "${auth_touched:-0}" -gt 0 ]; then
        signers=$(printf '%s' "$signoff" | tr ';' '\n' | tr '[:upper:]' '[:lower:]' | sed -E 's/\(.*\)//g; s/^[[:space:]]+|[[:space:]]+$//g' | sed -E 's/^(the )?gemini.*$/gemini/; s/^(the )?(meta )?muse.*$/muse/' | grep -E '^(gemini|muse)$' | sort -u | wc -l)
        [ "$signers" -lt 2 ] && fail "$skill: this change touches auth or security, so it needs two independent signoffs (found $signers)"
      fi ;;
  esac
  case "$skill" in
    dotnet-code-reviewer|domain-driven-design|review-process|ddd)
      if [ "$applies" = yes ]; then
        if [ -z "$signoff" ] || [ "$signoff" = "-" ]; then fail "$skill: needs an independent signoff, not the author"
        elif [ -n "$author" ] && [ "$(echo "$signoff" | tr '[:upper:]' '[:lower:]')" = "$(echo "$author" | tr '[:upper:]' '[:lower:]')" ]; then fail "$skill: signoff is the author"; fi
      fi ;;
  esac
done <<<"$rows"

cov=$(grep -m1 -E '^coverage-new:' "$evidence" | sed -E 's/^coverage-new:[[:space:]]*//; s/[[:space:]]*$//; s/%$//')
if [ -z "$cov" ]; then fail "no coverage of the new code (write 'coverage-new: <percent>')"
elif ! echo "$cov" | grep -qE '^[0-9]+(\.[0-9]+)?$'; then fail "coverage value is not a number: $cov"
elif ! awk -v c="$cov" 'BEGIN{exit !(c+0 >= 90)}'; then fail "coverage of the new code is ${cov}%, below the 90% bar"
else ok "coverage of the new code: ${cov}%"; fi

echo
echo "skills-gate: $([ $fails -eq 0 ] && echo PASS || echo "FAIL ($fails)") | commit $head_short | skills-ref ${skills_ref:-missing} | coverage ${cov:-missing}"
[ $fails -eq 0 ] || exit 1
