#!/bin/bash
# SessionEnd hook: fires once when the session truly ends. Finalizes the
# running draft (if any) into a proper second-brain skill session summary
# -- correct frontmatter, hub wikilink, validated -- or decides the
# session was trivial and skips.
#
# Design note: the headless model is given NO Bash access at all -- only
# a bare "Read" allowedTools rule (empirically, Read is NOT unrestricted
# by default in headless -p mode, contrary to interactive-session
# behavior -- it needs to be explicitly granted same as anything else)
# and Write/Edit via --permission-mode acceptEdits. Taxonomy lookup, the
# recent-files list for dedup checking, and validation all happen here in
# the wrapper script instead, which has genuine unrestricted bash and
# needs no permission matching at all. This is the fix for two separate
# failures already hit in production: a --allowedTools "Edit(path)" rule
# silently not granting writes, and a --allowedTools "Bash(python3
# validate.py:*)" rule breaking the moment the model quoted the path
# differently than the rule's literal prefix expected. Neither class of
# bug can recur if the model never touches Bash for these steps at all --
# "Read" as a bare tool name has no path pattern to mismatch against.
set -uo pipefail

# Recursion guard: the two `claude -p` calls below are themselves Claude
# Code invocations and would otherwise re-trigger this same SessionEnd
# hook (and the Stop/SessionStart hooks) on completion, fanning out
# indefinitely -- confirmed empirically: a plain `claude -p "hi"` chained
# into SessionStart -> SessionEnd -> a nested finalize invocation. Any
# nested call exports SECOND_BRAIN_HOOK so this hook no-ops immediately.

if [ -n "${SECOND_BRAIN_HOOK:-}" ]; then
  exit 0
fi

# Publish whatever this session wrote to the vault, so Claude on the iPhone
# sees it without waiting for the next session. On a trap, not a line at the
# bottom: this script has several early-exit paths, and a summary that was
# written but never pushed is invisible from the phone.
trap '"$HOME/.claude/skills/second-brain/helpers/vault_git_sync.sh" push >/dev/null 2>&1 || true' EXIT

# CLAUDE_CODE_EXECPATH is fixed when the session starts, so a Claude Code
# upgrade mid-session (Homebrew removes the old version's folder) leaves it
# pointing at a binary that no longer exists. Only trust it if it's still there.
CLAUDE_BIN="${CLAUDE_CODE_EXECPATH:-}"
[ -x "$CLAUDE_BIN" ] || CLAUDE_BIN="$(command -v claude || echo "$HOME/.local/bin/claude")"
. "$(dirname "${BASH_SOURCE[0]}")/vault_config.sh"   # sets VAULT
SESSIONS="$VAULT/Claude Archive/Sessions"
DRAFT_DIR="$SESSIONS/.drafts"
HELPERS="$HOME/.claude/skills/second-brain/helpers"
VALIDATE_PY="$HELPERS/validate.py"
LOG="$HELPERS/session_hooks.log"

input=$(cat)
transcript=$(echo "$input" | jq -r '.transcript_path // empty')
session_id=$(echo "$input" | jq -r '.session_id // empty')
reason=$(echo "$input" | jq -r '.reason // empty')

# reason=resume means the user switched to another session, not that this one
# is over -- they may well come back to it. Finalizing here would summarize
# partial work and (worse) delete the draft on the way out, so the eventual
# real end has to rebuild from scratch, and the dedup check would then see
# the premature summary as existing coverage and skip the complete one.
# Bail before that: leave the draft in place for the Stop hook to keep
# extending. If the session never does resume, the draft ages out and the
# status dashboard reports it as stale.
if [ "$reason" = "resume" ]; then
  echo "$(date '+%F %T') - SessionEnd: $session_id ended via resume, leaving draft for later" >> "$LOG"
  exit 0
fi

if [ -z "$transcript" ] || [ ! -f "$transcript" ]; then
  echo "$(date '+%F %T') - SessionEnd: no transcript, skipping" >> "$LOG"
  exit 0
fi

lines=$(wc -l < "$transcript" | tr -d ' ')
draft="$DRAFT_DIR/${session_id}.md"

if [ "$lines" -lt 6 ]; then
  echo "$(date '+%F %T') - SessionEnd: $session_id too short ($lines lines), skipping" >> "$LOG"
  [ -n "$session_id" ] && rm -f "$draft"
  exit 0
fi

draft_note=""
if [ -f "$draft" ]; then
  draft_note="A running draft from this session's Stop hook already exists at: $draft -- read it first as a head start, then verify/expand against the full transcript if needed."
fi

# Precompute everything the model would otherwise need Bash for.
today="$(date '+%Y-%m-%d')"
taxonomy="$(python3 "$HELPERS/list_taxonomy.py" 2>&1)"
recent_sessions="$(ls -1 "$SESSIONS"/*.md 2>/dev/null | xargs -n1 basename 2>/dev/null | sort -r | head -8)"

# The transcript is mostly tool *results* -- a 5-hour session measured 5.1 MB
# across 2529 lines. The model here has `Read` and no Bash, and Read caps at
# 2000 lines with per-line truncation, so pointing it at the raw path meant it
# could never actually read the session: it fell back to the Stop hook's
# 200-word rolling draft and wrote 200-word-shaped summaries of five-hour
# sessions. Digest it here instead (same as taxonomy above) and inline the
# result -- inlining, not a path, because a 150 KB digest sits right on Read's
# truncation boundary and this hook has twice been broken by a tool grant
# behaving differently than assumed.
digest="$(python3 "$HELPERS/transcript_digest.py" "$transcript" 2>/dev/null)"
if [ -n "$digest" ]; then
  digest_block="Below is a digest of the full session -- every user turn and every assistant reply in order, with a one-line trace per tool call (dropping tool output, subagent turns, and thinking). This is your primary source; summarize from it, not from the running draft.

$digest"
else
  digest_block="No digest could be produced; the raw transcript is at $transcript."
fi

# Activity gate: below 2 real user turns + tool calls (greetings, /login, one
# lookup) Sonnet would only read the digest to skip it; see activity() in
# transcript_digest.py. Fails open: no digest or a bad count proceeds. The
# draft is moved, not deleted, so a wrong skip can be recovered by hand.
activity=""
[ -n "$digest" ] && activity="$(printf '%s' "$digest" | python3 "$HELPERS/transcript_digest.py" - --activity 2>/dev/null)"
if [[ "$activity" =~ ^[0-9]+$ ]] && [ "$activity" -lt 2 ]; then
  echo "$(date '+%F %T') - SessionEnd: $session_id activity gate skip (activity=$activity)" >> "$LOG"
  if [ -f "$draft" ]; then
    mkdir -p "$DRAFT_DIR/.gate-skipped"
    mv "$draft" "$DRAFT_DIR/.gate-skipped/"
  fi
  exit 0
fi

echo "$(date '+%F %T') - SessionEnd: invoking claude -p to finalize $session_id" >> "$LOG"

prompt=$(printf '%s\n\n%s\n\n%s\n%s\n\n%s\n%s\n\n%s\n\n%s\n\n%s\n\n%s\n\n%s' \
  "Apply the second-brain skill's \"save session summary\" operation to the Claude Code session that just ended. Read ~/.claude/skills/second-brain/SKILL.md and follow its \"Operation: save session summary\" section exactly, including the skip criteria -- most sessions should NOT get a summary; only genuinely substantial work clears the bar (\"would the user want to find this six months from now?\")." \
  "Today's actual local date is $today -- use this exact date for the summary's date: frontmatter and filename. Do NOT use timestamps embedded in the transcript for this; those are UTC and can land a day ahead of local time." \
  "Current real project/topic taxonomy (already looked up for you -- do not guess or invent an ID not listed here):" \
  "$taxonomy" \
  "Filenames already in Claude Archive/Sessions/ (newest first, for checking overlap -- a single conversation can end up split across multiple session IDs, each independently triggering this hook; if one of these already covers essentially the same work as this transcript, SKIP -- do not write a near-duplicate. IMPORTANT: skip means write nothing at all. Never open an existing file and replace or rewrite its content, even a file that looks related -- that silently destroys whatever it covered that this transcript doesn't. If existing coverage is merely incomplete, that's still a reason to skip, not to overwrite; leave it for a human to decide whether to merge. Only ever CREATE a new file at a new path, or write nothing.):" \
  "$recent_sessions" \
  "$draft_note" \
  "$digest_block" \
  "Write for the user six months out, and match the length of the session: a five-hour session earns a thorough note, not a headline list. Name the real artifacts -- file paths, type and function names, commands, commit subjects -- the tool traces above give you these, so do not settle for \"the stats service was consolidated\". Preserve the reasoning: what was tried and rejected and why, the constraint behind each decision, the bugs found and their root cause. Skip only what is genuinely ephemeral. If the session clears the bar and nothing above already covers it: use exactly one of project: or topic: in the frontmatter (never both, never invented), and write the summary to $SESSIONS/. You have no Bash access in this call -- do not attempt to run any command; just use your file-writing tool directly. If the session doesn't clear the bar, do nothing." \
  "Hub status: if you wrote a summary, Read its hub note (Projects/<Name>.md or Notes/Topics/<Name>.md) and look at its ## Status section. Do NOT edit the hub's Status section yourself, and do not add the session link to the hub either -- the wrapper does both. If this session changed what is true now (a decision, a milestone, a new next step, something finished or dropped), print the hub's COMPLETE updated status between a line STATUS-BEGIN and a line STATUS-END: keep every part of the current status that is still true, rewrite what changed, drop what is obsolete, and keep it about as long as the current status unless something is genuinely obsolete. This replaces the whole section, so never output only the delta. Put the STATUS block (or the STATUS: unchanged line) in your FINAL message, immediately before the WROTE line -- only your final message is read. If the session changed nothing about the hub's overall status, print the single line STATUS: unchanged instead. No status output at all if you skipped." \
  "When you finish, your FINAL line must be exactly one of:
WROTE: <the full absolute path you wrote>
SKIPPED: <one-line reason>
No other text after that line.")

# `env -u ANTHROPIC_API_KEY`: credential precedence is API key BEFORE OAuth,
# and Claude Code injects a key into its own env which children inherit --
# so without this, hook calls bill pay-per-token API credits even when
# logged into a subscription. `--strict-mcp-config` drops MCP server
# definitions this call never uses. Deliberately NOT touching --allowedTools
# or adding --tools here: this hook's tool permissions are load-bearing (see
# the design note at the top) and have broken twice before. The prompt goes
# in on stdin: it inlines the digest, which on a long session is big enough to
# hit the argument limit that already broke the Stop hook.
response=$(printf '%s' "$prompt" | SECOND_BRAIN_HOOK=1 env -u ANTHROPIC_API_KEY "$CLAUDE_BIN" -p \
  --model claude-sonnet-5 \
  --add-dir "$VAULT" \
  --permission-mode acceptEdits \
  --allowedTools "Read" \
  --strict-mcp-config \
  2>&1)

echo "$response" >> "$LOG"

outcome_line=$(echo "$response" | grep -E '^(WROTE|SKIPPED):' | tail -1)
saved=""

if [[ "$outcome_line" == WROTE:* ]]; then
  written_path="$(echo "${outcome_line#WROTE:}" | xargs)"
  if [ -f "$written_path" ]; then
    validation_output=$(python3 "$VALIDATE_PY" "$written_path" 2>&1)
    if echo "$validation_output" | grep -q "ERRORS:"; then
      echo "$(date '+%F %T') - SessionEnd: validation failed for $written_path, attempting one fix" >> "$LOG"
      echo "$validation_output" >> "$LOG"
      fix_prompt="The summary you just wrote at $written_path failed validation:

$validation_output

Fix the frontmatter/content in that exact file to address these specific errors (you have no Bash access, use your file-editing tool directly). Reply with only: WROTE: $written_path"
      fix_response=$(SECOND_BRAIN_HOOK=1 env -u ANTHROPIC_API_KEY "$CLAUDE_BIN" -p "$fix_prompt" \
        --model claude-haiku-4-5-20251001 \
        --add-dir "$VAULT" \
        --permission-mode acceptEdits \
        --allowedTools "Read" \
        --strict-mcp-config \
        2>&1)
      echo "$fix_response" >> "$LOG"
      validation_output2=$(python3 "$VALIDATE_PY" "$written_path" 2>&1)
      if echo "$validation_output2" | grep -q "ERRORS:"; then
        echo "$(date '+%F %T') - SessionEnd: still invalid after fix attempt, removing: $written_path" >> "$LOG"
        echo "$validation_output2" >> "$LOG"
        rm -f "$written_path"
      else
        echo "$(date '+%F %T') - SessionEnd: validation passed after fix: $written_path" >> "$LOG"
        saved=1
      fi
    else
      echo "$(date '+%F %T') - SessionEnd: validation passed: $written_path" >> "$LOG"
      saved=1
    fi
  else
    echo "$(date '+%F %T') - SessionEnd: model reported WROTE but file not found: $written_path" >> "$LOG"
  fi
else
  echo "$(date '+%F %T') - SessionEnd: no summary written ($outcome_line)" >> "$LOG"
fi

# Hub status refresh. The model only proposes the text; update_hub_status.py
# does the edit (Status section only, shrink-guarded), in keeping with the
# design note at the top: mechanics in the wrapper, not in the model.
if [ -n "$saved" ]; then
  # Back-link from the hub to the new session (SKILL.md step 7). The model has
  # no Bash to run add_session_to_hub.py itself, so hook-written sessions used
  # to land with no edge from the hub side.
  hub_path=$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import update_hub_status as u; print(u.resolve_hub(sys.argv[2]))' "$HELPERS" "$(awk 'NR==1&&/^---/{f=1;next} f&&/^---/{exit} f&&/^(project|topic):/{sub(/^[a-z]+:[[:space:]]*/,"");gsub(/["\047[:space:]]/,"");print;exit}' "$written_path")" 2>/dev/null)
  if [ -n "$hub_path" ]; then
    one_line=$(awk '/^## Topic/{f=1;next} f&&NF{print;exit}' "$written_path" | cut -c1-200)
    link_out=$(python3 "$HELPERS/add_session_to_hub.py" --hub "$hub_path" --session "$(basename "$written_path" .md)" --date "$today" --summary "${one_line:-session summary}" 2>&1)
    echo "$(date '+%F %T') - SessionEnd: hub back-link: $link_out" >> "$LOG"
  fi
  status_text=$(printf '%s\n' "$response" | awk '/^STATUS-BEGIN[[:space:]]*$/{f=1;next} /^STATUS-END[[:space:]]*$/{f=0} f')
  hub_id=$(awk 'NR==1&&/^---/{f=1;next} f&&/^---/{exit} f&&/^(project|topic):/{sub(/^[a-z]+:[[:space:]]*/,"");gsub(/["\047[:space:]]/,"");print;exit}' "$written_path")
  if [ -n "$status_text" ] && [ -n "$hub_id" ]; then
    status_out=$(printf '%s\n' "$status_text" | python3 "$HELPERS/update_hub_status.py" --hub "$hub_id" --date "$today" --status-file - 2>&1)
    echo "$(date '+%F %T') - SessionEnd: hub status ($hub_id): $status_out" >> "$LOG"
  else
    echo "$(date '+%F %T') - SessionEnd: hub status unchanged (hub=${hub_id:-none})" >> "$LOG"
  fi
fi

# Only a saved summary makes the draft redundant. A skip is not always a
# verdict on the session: with no matching hub the model has to skip even a
# five-hour session, and deleting the draft then lost it outright. Move it
# aside instead (same as the activity gate), out of the dashboard's view.
if [ -n "$saved" ]; then
  rm -f "$draft"
elif [ -f "$draft" ]; then
  mkdir -p "$DRAFT_DIR/.skipped"
  mv "$draft" "$DRAFT_DIR/.skipped/"
fi
echo "$(date '+%F %T') - SessionEnd: done for $session_id" >> "$LOG"
exit 0
