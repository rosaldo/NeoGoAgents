#!/usr/bin/env bash
# NeoGoAgents status line, shared by every harness whose status line is a command
# that receives a JSON snapshot on stdin (Claude Code, Qwen Code, Antigravity CLI —
# NeoGoAgents docs, "Status line per harness"). Fields are recognized by their SHAPE, never by
# harness name; a field the payload lacks is simply left out.
#   [Opus 5] ████░░░░░░ 42% ctx | [5h] ███░░░░░░░ 34% ↻14:30 | [7d] █░░░░░░░░░ 12% ↻mon13:00
#   /srv/app <main>
# Context bar turns yellow at 50% and red at 75% — the cue to start a fresh
# session and run /maestro (the ledger brings the pipeline back). The 5h / 7d
# figures are the subscription rate limits; absent on API-key billing.
#
# Path and branch get their own row: an absolute path is as long as it is, and
# crowding it onto the meters line pushes them out of view on a narrow terminal.
# They answer "where am I", not "how much is left".
#
# WHY THE TIMER, AND WHY THE mtime GATE
# Claude Code re-runs a status line when a new ASSISTANT MESSAGE arrives. A
# coordinator waiting on background subagents produces none — and those subagents
# spend the SAME 5h/7d quota, so both bars sat still exactly when they were moving
# fastest. No hook can force a refresh, so the installer sets a short
# `refreshInterval`; each tick is what brings fresh `rate_limits` in.
#
# A short tick only stays cheap if an idle tick is cheap. `git branch` is the
# expensive part, so it runs only when something actually happened: the newest
# mtime across THIS session's transcript and its subagents'. Idle ticks reuse the
# cached branch. The mtime cannot be the trigger — nothing is running between
# ticks to look at it — but it decides whether a tick does any work.
# Installed by the NeoGoAgents installer; the per-harness wiring is the `statusline`
# entry of its tool catalog. Payload shapes read (first present wins):
#   model    .model.display_name | .model (string)
#   context  .context_window.used_percentage
#   5h / 7d  .rate_limits.{five_hour,seven_day}.{used_percentage,resets_at}
#   quotas   .quota.<bucket>.{remaining_fraction,reset_in_seconds}
#   folder   .workspace.current_dir | .cwd
#   branch   .git.branch | `git branch --show-current` in the folder
input=$(cat)

# One jq for every scalar field.
# Joined by US (0x1f), not tab: tab is IFS whitespace, so an empty field (no
# transcript_path in Qwen's payload, say) would collapse and shift every later field.
IFS=$'\x1f' read -r model dir pct sid transcript five_u five_r seven_u seven_r pbranch <<<"$(
  jq -r '[ ((.model | if type == "object" then .display_name else . end) // "?"),
           (.workspace.current_dir // .cwd // ""),
           (.context_window.used_percentage | if type == "number" then floor else "" end),
           .session_id // "",
           .transcript_path // "",
           (.rate_limits.five_hour.used_percentage | if type == "number" then floor else "" end),
           .rate_limits.five_hour.resets_at // "",
           (.rate_limits.seven_day.used_percentage | if type == "number" then floor else "" end),
           .rate_limits.seven_day.resets_at // "",
           (.git.branch // .workspace.branch // "")
         ] | map(tostring | gsub("[\u001f\n]"; " ")) | join("\u001f")' <<<"$input" 2>/dev/null
)"
model="${model:-?}"   # empty or invalid stdin: jq printed nothing

# Persist the raw quotas so other tools (e.g. a PreToolUse gate) can read them.
# Atomic tmp+mv: a reader never sees a half-written file. Skipped when absent.
if [[ -n "$five_u$seven_u" ]]; then
  snap="$HOME/.claude/state/rate-limits.json"
  jq -c '{five_hour: .rate_limits.five_hour, seven_day: .rate_limits.seven_day, observed_at: (now | floor)}' \
    <<<"$input" > "$snap.$$" 2>/dev/null && mv -f "$snap.$$" "$snap" 2>/dev/null || rm -f "$snap.$$" 2>/dev/null
fi

color() { if (( $1 >= 75 )); then printf '\033[31m'; elif (( $1 >= 50 )); then printf '\033[33m'; else printf '\033[32m'; fi; }

bar() { local b="" i; for ((i=0;i<$1/10;i++)); do b+="█"; done; for ((i=$1/10;i<10;i++)); do b+="░"; done; printf '%s' "$b"; }
# A field the payload lacks is left out, never shown as 0%.
out=$(printf '[%s]' "$model")
if [[ "$pct" =~ ^[0-9]+$ ]]; then
  out+=$(printf ' %s%s %d%%\033[0m ctx' "$(color "$pct")" "$(bar "$pct")" "$pct")
fi

# Subscription quotas (absent on API-key billing). Reset shown as HH:MM for
# the 5h window and weekday+HH:MM (locale abbreviation) for the 7d window.
fmt_reset() { date -d "@$1" +"$2" 2>/dev/null || date -r "$1" +"$2"; }
quota() {  # quota <label> <used> <resets_at> <date-format>
  local reset=""
  [[ "$2" =~ ^[0-9]+$ ]] || return 0
  [[ "$3" =~ ^[0-9]+$ ]] && reset=" ↻$(fmt_reset "$3" "$4")"
  out+=$(printf ' | [%s] %s%s %d%%\033[0m%s' "$1" "$(color "$2")" "$(bar "$2")" "$2" "$reset")
}
quota 5h "$five_u" "$five_r" '%H:%M'
quota 7d "$seven_u" "$seven_r" '%a%H:%M'

# Named quota buckets (e.g. Antigravity's `quota`): one bar per bucket, labelled by
# its id, used% = 1 - remaining_fraction, reset = now + reset_in_seconds. A reset
# more than a day away also shows the weekday.
now=$(date +%s)
while IFS=$'\t' read -r qid qused qin; do
  [[ -n "$qid" ]] || continue
  qreset=""; qfmt='%H:%M'
  if [[ -n "$qin" ]]; then
    qreset=$(( now + qin )); (( qin > 86400 )) && qfmt='%a%H:%M'
  fi
  quota "$qid" "$qused" "$qreset" "$qfmt"
done <<<"$(jq -r '(.quota // {}) | if type == "object" then to_entries[] else empty end
  | select((.value | type) == "object" and (.value.remaining_fraction | type) == "number" and (.value.disabled != true))
  | [ .key, ((1 - .value.remaining_fraction) * 100 | floor | if . < 0 then 0 elif . > 100 then 100 else . end),
      (.value.reset_in_seconds // "" | if type == "number" then floor else "" end) ] | @tsv' <<<"$input" 2>/dev/null)"

# The activity signal: newest write by me or by any of my subagents. The subagent
# transcripts live under the scratchpad for this session, whose slug is the
# transcript's own directory name.
atividade() {
  local slug tasks
  [[ -n "$transcript" ]] || { printf '0'; return; }
  slug=$(basename "$(dirname "$transcript")")
  tasks="${TMPDIR:-/tmp}/claude-$(id -u)/$slug/$sid/tasks"
  find "$transcript" "$tasks" -type f -printf '%T@\n' 2>/dev/null |
    awk 'BEGIN{m=0} $1>m{m=$1} END{printf "%d", m}'
}

# Where I am: the absolute path, and the branch OF THAT PATH. The branch is read
# only when the activity signal moved; otherwise the cache answers. Keyed by
# session_id — stable for the session, unique across them. `$$` would change on
# every invocation and defeat the cache.
linha2=""
if [[ -n "$dir" ]]; then
  linha2="$dir"
  cache="${TMPDIR:-/tmp}/agency-statusline-$sid"
  agora=$(atividade)
  # The newline matters: `read` returns non-zero on EOF without a delimiter, and
  # a false read would send every tick down the git path — a cache that looks
  # present and never hits.
  visto=""; cached=""
  [[ -r "$cache" ]] && IFS='|' read -r visto cached < "$cache"
  if [[ -n "$pbranch" ]]; then
    branch="$pbranch"                      # the harness already knows it
  elif [[ "$agora" != 0 && -n "$visto" && "$visto" == "$agora" ]]; then   # no transcript = no signal: always read
    branch="$cached"
  else
    branch=$(git -C "$dir" --no-optional-locks branch --show-current 2>/dev/null)
    printf '%s|%s\n' "$agora" "$branch" > "$cache" 2>/dev/null || true
  fi
  [[ -n "$branch" ]] && linha2+=" <$branch>"
fi

printf '%b\n' "$out"
if [[ -n "$linha2" ]]; then printf '%s\n' "$linha2"; fi
exit 0
