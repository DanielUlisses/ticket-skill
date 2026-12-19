#!/usr/bin/env bash
# status.sh — the project coordinator's status line: one or two sentences on
# where the project stands ("03 is ready for your review. 04 is testing."),
# which tk-hub shows on its Dashboard beside the project, live.
#
# It lives in <dir>/status.json as {"text", "at"}; tk-hub's daemon carries it
# unchanged as health.grills[].status, and the hub stores none of it. Only this
# script writes the file: the coordinator after each batch of events and on its
# heartbeat, never by hand.
#
# Usage: status.sh <dir> <verb> ...
#   set <text>        write the status. The same text as now leaves the file
#                     untouched (prints UNCHANGED), so `at` says when the
#                     project last changed, not when it was last looked at
#   show [--json]     the status and its age
#   heartbeat         the inbox watcher's (coordinator-inbox.sh): drop one
#                     `heartbeat` event in <dir>/inbox/ when the status is older
#                     than TICKET_STATUS_HEARTBEAT_S (default 3600) and
#                     something happened since it was written (journal.log or a
#                     ticket file of a short-loop board changed), or when there is
#                     no status at all. One pending heartbeat at a time; nothing
#                     changed, no event, so a quiet project costs no turn.
#
# A heartbeat event: {"at", "kind": "heartbeat", "board": "", "nn": null,
# "repo": "", "text", "status_at"}. docs/agents/project-coordinator.md, The
# status line.
set -euo pipefail

usage="usage: status.sh <dir> set <text> | show [--json] | heartbeat"
die() { echo "status.sh: $*" >&2; exit 2; }
DIR="${1:-}"; VERB="${2:-}"
[[ -n "$DIR" && -n "$VERB" ]] || die "$usage"
shift 2
[[ -d "$DIR" ]] || die "no folder $DIR"
command -v jq >/dev/null || die "jq not found"
FILE="$DIR/status.json"
INBOX="$DIR/inbox"
TEXT_MAX=280
HEARTBEAT_S="${TICKET_STATUS_HEARTBEAT_S:-3600}"

now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }
mtime() { stat -c %Y "$1" 2>/dev/null || echo 0; }

# The shapes tk-hub refuses as secrets: the status is shown on a page.
looks_secret() {
  grep -qE -- '-----BEGIN [A-Z ]*PRIVATE KEY-----|ops_[A-Za-z0-9_-]{16,}|(ghp|gho|ghs|ghu|ghr)_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-ant-[A-Za-z0-9_-]{16,}|AKIA[0-9A-Z]{16}|xox[abprs]-[A-Za-z0-9-]{10,}|[Bb]earer [A-Za-z0-9._~+/=-]{20,}' <<<"$1"
}

current_text() { [[ -s "$FILE" ]] && jq -r '.text // ""' "$FILE" 2>/dev/null || true; }

case "$VERB" in
  set)
    text="$*"
    text="$(tr '\n\t' '  ' <<<"$text" | sed -E 's/ +/ /g; s/^ //; s/ $//')"
    [[ -n "$text" ]] || die "say where the project stands: status.sh <dir> set \"03 is ready for your review. 04 is testing.\""
    (( ${#text} <= TEXT_MAX )) || die "the status is longer than $TEXT_MAX characters: one or two sentences, what moved and what waits on him"
    looks_secret "$text" && die "that looks like a secret; the status is shown in the hub"
    exec 9>>"$DIR/.status.lock"
    flock -w 10 9 || die "status.json is locked"
    if [[ "$(current_text)" == "$text" ]]; then echo "UNCHANGED"; exit 0; fi
    tmp="$(mktemp "$DIR/.status.XXXXXX")"
    jq -n --arg text "$text" --arg at "$(now_iso)" '{text: $text, at: $at}' >"$tmp"
    mv "$tmp" "$FILE"
    printf '%s status: %s\n' "$(now_iso)" "$text" >>"$DIR/journal.log"
    echo "SET $text"
    ;;

  show)
    [[ -s "$FILE" ]] || { [[ "${1:-}" == --json ]] && echo 'null' || echo "no status yet"; exit 0; }
    if [[ "${1:-}" == --json ]]; then jq -c . "$FILE"; exit 0; fi
    age=$(( ($(date +%s) - $(mtime "$FILE")) / 60 ))
    printf '%s (%s min ago)\n' "$(current_text)" "$age"
    ;;

  heartbeat)
    [[ -d "$INBOX" ]] || exit 0
    # One heartbeat waiting is enough.
    compgen -G "$INBOX/*-heartbeat.json" >/dev/null && exit 0
    now="$(date +%s)"; at="$(mtime "$FILE")"
    if [[ -s "$FILE" ]]; then
      (( now - at >= HEARTBEAT_S )) || exit 0
      changed=0
      (( $(mtime "$DIR/journal.log") > at )) && changed=1
      if (( ! changed )) && [[ -f "$DIR/repos" ]]; then
        while IFS= read -r r; do
          [[ -n "$r" && -d "$r/.scratch" ]] || continue
          for m in "$r"/.scratch/*/loop; do
            [[ -f "$m" ]] || continue
            if [[ -n "$(find "${m%/loop}" -maxdepth 1 -name '[0-9]*.md' -newer "$FILE" -print -quit 2>/dev/null)" ]]; then changed=1; break 2; fi
          done
        done <"$DIR/repos"
      fi
      # journal.log is also where `status.sh set` writes: a line newer than the
      # status by a few seconds is the set itself, not news.
      if (( changed )) && (( $(mtime "$DIR/journal.log") - at <= 5 )) && [[ "$(tail -n1 "$DIR/journal.log" 2>/dev/null)" == *" status: "* ]]; then changed=0; fi
      (( changed )) || exit 0
      why="the status is $(( (now - at) / 60 )) min old and the project moved since"
    else
      why="there is no status yet"
    fi
    stamp="$(date -u +%Y%m%dT%H%M%S)"
    f="$INBOX/$stamp-heartbeat.json"
    jq -n --arg at "$(now_iso)" --arg text "Heartbeat: $why. Check the boards and rewrite the status line." \
          --arg sat "$( [[ -s "$FILE" ]] && jq -r '.at // ""' "$FILE")" \
      '{at: $at, kind: "heartbeat", board: "", nn: null, repo: "", text: $text, status_at: (if $sat == "" then null else $sat end)}' >"$f.tmp"
    mv "$f.tmp" "$f"
    echo "${f##*/}"
    ;;

  *) die "$usage" ;;
esac
