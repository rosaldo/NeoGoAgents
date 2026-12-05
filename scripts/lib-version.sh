#!/usr/bin/env bash
#
# lib-version.sh — the fork's version rule, shared by commit.sh and
# backfill-version-tags.sh so a backfilled version and a committed one can
# never disagree. Sourced, not executed. Bash 3.2+.

# bump_version <type> <X.Y.Z> — prints the next version; fails on an unknown type.
#   patch: fix security debug docs chore test build perf
#   minor: feat refactor
#   major: major
bump_version() {
  local major minor patch
  [[ "$2" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  IFS=. read -r major minor patch <<< "$2"
  case "$1" in
    fix | security | debug | docs | chore | test | build | perf) patch=$((patch + 1)) ;;
    feat | refactor) minor=$((minor + 1)); patch=0 ;;
    major) major=$((major + 1)); minor=0; patch=0 ;;
    *) return 1 ;;
  esac
  echo "${major}.${minor}.${patch}"
}

# subject_prefix <type> — the word that opens the release subject. security and
# debug are fixes, and say so.
subject_prefix() {
  case "$1" in
    security | debug) echo fix ;;
    *) echo "$1" ;;
  esac
}

# commit_type <subject> — the Conventional Commits type of a subject
# ("feat(scope): x" -> feat). A breaking "type!:" is not matched on purpose:
# this rule has an explicit "major" type, and a guessed major is worse than a refusal.
commit_type() {
  [[ "$1" =~ ^([a-z]+)[\(:] ]] || return 1
  echo "${BASH_REMATCH[1]}"
}

# task_code_in_message <message> — prints the first task or finding code in the
# message and returns 0; with none, returns 1. Owner's rule: a commit links to its
# work only by type + title + description, never by a code (T11, R1a, B-e1, "task 12").
# The message is split into tokens (separators: everything outside [A-Za-z0-9_.-]);
# a token that is not a code as a whole is also checked part by part, split on . and _
# (policy.T11.done, T11_fix). Refused shapes:
#   T<n>[.<n>][suffix]  T11 T33.1 T15fix-b T10b-1 QA-T11 T-11 — always, however short
#   t<nn>[suffix]       t11 t15fix-b — lowercase only from 2 digits on (t3.micro passes)
#   L-<a..>n            B-e1 M-fb1 — letter, hyphen, lowercase, number
#   [PREFIX-]L<n>[a..]  R1 D6 L2 R1a B1d O1-A FR-P8 — one capital + 1-2 digits
#   TASK_CODE_WORDS     word + [-: ]* + [#] + number: task 12, Task: 12, task-12, QA-round-2,
#                       fatia 4, story 030.7, rev.9, QA rev2, rodada 2
#   TASK_CODE_EXTRA     extra whole-token shapes: FR-05
# Allowed although they have the L<n> shape: TASK_CODE_ALLOW (whole token or part) and
# TASK_CODE_ALLOW_PHRASES (a code followed by the word that makes it a name: M2 chip,
# L2 cache; a bare L1/L2 is still refused). Owner decision 2026-12-04 added F5, R2, D1,
# P95, P0, P1, C99, C11, X11, M<n> Mac and L1/L2 cache.
# Tokens with 2+ capitals (EC2, VP9, GA4, SS3), lowercase (v2.58.1, x86_64, t3) or a
# dot/digits after (H.264, H264, SHA-256, UTF-8, GO-2026-6278) lack the shapes and pass.
# The four lists below are the owner's vocabulary decisions: change them, not the code.
TASK_CODE_WORDS='tasks?|tarefas?|qa[-: ]*round|fatias?|story|rev\.?|rodadas?'
TASK_CODE_EXTRA='^N?FR-[0-9]+$'
TASK_CODE_ALLOW='^(H[1-6]|S3|D3|V[0-9]+|K8s|I18n|L10n|A11y|F5|R2|D1|P95|P0|P1|C99|C11|X11)$'
TASK_CODE_ALLOW_PHRASES='M[1-9] (chip|Pro|Max|Ultra|Mac)|L[12] cache'

# task_code_token <token> — true when one token, alone, has a task code shape.
task_code_token() {
  local t="$1"
  while [[ "$t" == [.-]* ]]; do t="${t#?}"; done
  while [[ "$t" == *[.-] ]]; do t="${t%?}"; done
  [[ -n "$t" ]] || return 1
  [[ "$t" =~ $TASK_CODE_ALLOW ]] && return 1
  [[ "$t" =~ ^([A-Za-z]+-)*T-?[0-9]+(\.[0-9]+)*[a-z0-9]*(-[[:alnum:]]+)*$ ]] \
    || [[ "$t" =~ ^([A-Za-z]+-)*t[0-9]{2,}(\.[0-9]+)*[a-z0-9]*(-[[:alnum:]]+)*$ ]] \
    || [[ "$t" =~ ^[A-Z]-[a-z]{1,3}[0-9]+[a-z0-9]*$ ]] \
    || [[ "$t" =~ ^([A-Z]+-)?[A-Z][0-9]{1,2}[a-z]*(-[[:alnum:]]+)?$ ]] \
    || { [[ -n "$TASK_CODE_EXTRA" ]] && [[ "$t" =~ $TASK_CODE_EXTRA ]]; } || return 1
  TASK_CODE_HIT="$t"
}

task_code_in_message() {
  local msg token part LC_ALL=C
  msg="$(printf '%s\n' "$1" | sed -E "s/(^|[^[:alnum:]])($TASK_CODE_ALLOW_PHRASES)([^[:alnum:]]|\$)/\\1\\3/g")"
  token="$(printf '%s\n' "$msg" | grep -oiE "(^|[^[:alnum:]])($TASK_CODE_WORDS)[-: ]*#?[0-9]+" | head -1)"
  if [[ -n "$token" ]]; then echo "${token#[^[:alnum:]]}"; return 0; fi
  while IFS= read -r token; do
    if task_code_token "$token"; then echo "$TASK_CODE_HIT"; return 0; fi
    [[ "$token" == *[._]* ]] || continue
    while IFS= read -r part; do
      if task_code_token "$part"; then echo "$TASK_CODE_HIT"; return 0; fi
    done < <(printf '%s\n' "$token" | tr '._' '\n\n')
  done < <(printf '%s\n' "$msg" | tr -cs '[:alnum:]_.-' '\n')
  return 1
}
