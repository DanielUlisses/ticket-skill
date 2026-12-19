#!/usr/bin/env bash
# ask.sh — what the project coordinator waits on the developer for, as cards
# tk-hub shows on its Dashboard and in the project's chat: a PR to review, a
# go/no-go, a task only he can do (a manual deploy), an agent's question, a plan
# for a simple request.
#
# They live in <dir>/asks.json, a JSON array, written only by this script. tk-hub's
# daemon carries it unchanged as health.grills[].asks; the hub stores none of
# it. When he answers a card in the hub, the daemon runs `ask.sh <dir> answer`,
# which marks the ask answered and drops an `answer` event in <dir>/inbox/ for
# the coordinator to act on.
#
# An ask: {"id": "a<N>", "kind": "review|decide|task|question|plan", "label",
# "ticket"?: "<board>#<NN>", "pr"?: "<url or number>", "options"?: [...],
# "body"?, "created", "done"?: "<iso>", "answer"?, "by"?: "hub|chat|coordinator"}.
#
# Usage: ask.sh <dir> <verb> ...
#   add --kind <k> --label <text> [--ticket <board>#<NN>] [--pr <url|n>]
#       [--option <text>]... [--body <text> | --body-file <f>]
#                      a new open ask; prints its id. An open ask of the same
#                      kind, ticket and label is kept, not repeated (ADDED or
#                      EXISTS <id>)
#   list [--json] [--all]   the open asks (--all: answered ones too)
#   done <id>... [--answer <text>]   the coordinator closes an ask: he answered
#                      in the chat, or it no longer needs him (a PR merged)
#   answer <id> <text> the hub's: his answer from the card. Marks it done
#                      (by hub) and writes an `answer` event to the inbox
#   rm <id>...         drop an ask made by mistake
#
# Answered asks are kept TICKET_ASK_KEEP_H hours (default 48), then dropped.
# docs/agents/project-coordinator.md, Asks.
set -euo pipefail

usage="usage: ask.sh <dir> add --kind review|decide|task|question|plan --label <text> [--ticket <board>#<NN>] [--pr <ref>] [--option <o>]... [--body <t>|--body-file <f>] | list [--json] [--all] | done <id>... [--answer <t>] | answer <id> <text> | rm <id>..."
die() { echo "ask.sh: $*" >&2; exit 2; }
DIR="${1:-}"; VERB="${2:-}"
[[ -n "$DIR" && -n "$VERB" ]] || die "$usage"
shift 2
[[ -d "$DIR" ]] || die "no folder $DIR"
command -v jq >/dev/null || die "jq not found"
FILE="$DIR/asks.json"
INBOX="$DIR/inbox"
KEEP_H="${TICKET_ASK_KEEP_H:-48}"
LABEL_MAX=120
BODY_MAX=4000
OPEN_MAX=40

exec 9>>"$DIR/.asks.lock"
flock -w 10 9 || die "asks.json is locked"

now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }
load() { if [[ -s "$FILE" ]] && jq -e 'type == "array"' "$FILE" >/dev/null 2>&1; then cat "$FILE"; else echo '[]'; fi; }
# Saves stdin, dropping answered asks older than KEEP_H hours.
save() {
  local tmp cutoff; tmp="$(mktemp "$DIR/.asks.XXXXXX")"
  cutoff="$(date -u -d "-$KEEP_H hours" +%Y-%m-%dT%H:%M:%SZ)"
  jq --arg cutoff "$cutoff" 'map(select((.done // null) == null or .done >= $cutoff))' >"$tmp"
  mv "$tmp" "$FILE"
}

looks_secret() {
  grep -qE -- '-----BEGIN [A-Z ]*PRIVATE KEY-----|ops_[A-Za-z0-9_-]{16,}|(ghp|gho|ghs|ghu|ghr)_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-ant-[A-Za-z0-9_-]{16,}|AKIA[0-9A-Z]{16}|xox[abprs]-[A-Za-z0-9-]{10,}|[Bb]earer [A-Za-z0-9._~+/=-]{20,}' <<<"$1"
}

one_line() { tr '\n\t' '  ' <<<"$1" | sed -E 's/ +/ /g; s/^ //; s/ $//'; }

case "$VERB" in
  add)
    kind=""; label=""; ticket=""; pr=""; body=""; options=()
    while (( $# )); do
      case "$1" in
        --kind) kind="${2:-}"; shift 2 ;;
        --label) label="$(one_line "${2:-}")"; shift 2 ;;
        --ticket) ticket="${2:-}"; shift 2 ;;
        --pr) pr="${2:-}"; shift 2 ;;
        --option) options+=("$(one_line "${2:-}")"); shift 2 ;;
        --body) body="${2:-}"; shift 2 ;;
        --body-file) [[ -r "${2:-}" ]] || die "--body-file ${2:-}: not readable"; body="$(cat "$2")"; shift 2 ;;
        *) die "unknown option $1 — $usage" ;;
      esac
    done
    [[ "$kind" =~ ^(review|decide|task|question|plan)$ ]] || die "--kind is one of review, decide, task, question, plan"
    [[ -n "$label" ]] || die "an ask needs --label: what he does, in a few words (\"Review 03: export button\")"
    (( ${#label} <= LABEL_MAX )) || die "--label is longer than $LABEL_MAX characters: put the detail in --body"
    (( ${#body} <= BODY_MAX )) || die "--body is longer than $BODY_MAX characters: put the detail in artifacts/ and name the file"
    [[ -z "$ticket" || "$ticket" =~ ^[A-Za-z0-9._:-]+#[0-9]{1,3}$ ]] || die "--ticket is <board>#<NN> (itm-7010#03)"
    [[ -z "$pr" || "$pr" =~ ^(https://[^[:space:]]+|[0-9]+)$ ]] || die "--pr is the PR's URL or number"
    case "$kind" in
      decide) (( ${#options[@]} >= 2 )) || die "a decide ask needs two or more --option" ;;
      review) [[ -n "$pr" || -n "$ticket" ]] || die "a review ask names its --pr (or --ticket)" ;;
      plan) [[ -n "$body" ]] || die "a plan ask lists the tickets in --body (one per line: <repo>: <what>)" ;;
    esac
    (( ${#options[@]} <= 4 )) || die "at most four --option"
    looks_secret "$label $body ${options[*]-}" && die "that looks like a secret; asks are shown in the hub"
    cur="$(load)"
    existing="$(jq -r --arg k "$kind" --arg t "$ticket" --arg l "$label" \
      'map(select((.done // null) == null and .kind == $k and (.ticket // "") == $t and .label == $l)) | first | .id // ""' <<<"$cur")"
    [[ -z "$existing" ]] || { echo "EXISTS $existing"; exit 0; }
    (( $(jq '[.[] | select((.done // null) == null)] | length' <<<"$cur") < OPEN_MAX )) \
      || die "$OPEN_MAX asks are open already: close the ones he answered or that no longer need him (ask.sh <dir> done <id>)"
    n="$(jq '[.[].id | ltrimstr("a") | tonumber? // 0] | max // 0' <<<"$cur")"
    seq_file="$DIR/.asks.seq"; s="$(cat "$seq_file" 2>/dev/null || echo 0)"; [[ "$s" =~ ^[0-9]+$ ]] || s=0
    (( s > n )) && n="$s"
    id="a$((n + 1))"; echo "$((n + 1))" >"$seq_file"
    opts_json="$(jq -cn '$ARGS.positional' --args -- ${options[@]+"${options[@]}"})"
    jq --arg id "$id" --arg kind "$kind" --arg label "$label" --arg ticket "$ticket" --arg pr "$pr" \
       --arg body "$body" --argjson options "$opts_json" --arg created "$(now_iso)" \
       '. + [{id: $id, kind: $kind, label: $label, created: $created}
             + (if $ticket == "" then {} else {ticket: $ticket} end)
             + (if $pr == "" then {} else {pr: $pr} end)
             + (if ($options | length) == 0 then {} else {options: $options} end)
             + (if $body == "" then {} else {body: $body} end)]' <<<"$cur" | save
    printf '%s ask %s %s: %s%s\n' "$(now_iso)" "$id" "$kind" "$label" "${ticket:+ ($ticket)}" >>"$DIR/journal.log"
    echo "ADDED $id"
    ;;

  list)
    json=0; all=0
    for a in "$@"; do case "$a" in --json) json=1 ;; --all) all=1 ;; *) die "$usage" ;; esac; done
    cur="$(load)"
    (( all )) || cur="$(jq -c 'map(select((.done // null) == null))' <<<"$cur")"
    if (( json )); then jq . <<<"$cur"; exit 0; fi
    (( $(jq length <<<"$cur") )) || { echo "no open asks"; exit 0; }
    jq -r '.[] | "\(.id)\t\(.kind)\t\(.label)\(if .ticket then " (" + .ticket + ")" else "" end)\(if .done then "  — answered: " + (.answer // "done") else "" end)"' <<<"$cur"
    ;;

  done | answer)
    by=coordinator; answer=""; ids=()
    if [[ "$VERB" == answer ]]; then
      ids=("${1:-}"); shift || true; answer="$*"; by=hub
      [[ -n "${ids[0]}" && -n "$answer" ]] || die "answer <id> <text>"
    else
      while (( $# )); do
        case "$1" in --answer) answer="${2:-}"; shift 2 ;; *) ids+=("$1"); shift ;; esac
      done
      (( ${#ids[@]} )) || die "done <id>... [--answer <text>]"
      by=chat
    fi
    (( ${#answer} <= BODY_MAX )) || die "the answer is longer than $BODY_MAX characters"
    cur="$(load)"
    for id in "${ids[@]}"; do
      jq -e --arg id "$id" 'any(.[]; .id == $id)' <<<"$cur" >/dev/null || die "no ask $id (ask.sh <dir> list --all)"
      if [[ "$VERB" == answer ]] && jq -e --arg id "$id" 'any(.[]; .id == $id and (.done // null) != null)' <<<"$cur" >/dev/null; then
        echo "ALREADY $id was answered"; exit 3
      fi
    done
    at="$(now_iso)"
    cur="$(jq --args --arg at "$at" --arg answer "$answer" --arg by "$by" \
      'map(if (.id as $i | $ARGS.positional | index($i)) and (.done // null) == null
           then .done = $at | .by = $by | (if $answer == "" then . else .answer = $answer end) else . end)' "${ids[@]}" <<<"$cur")"
    save <<<"$cur"
    for id in "${ids[@]}"; do printf '%s ask %s answered (%s)%s\n' "$at" "$id" "$by" "${answer:+: $(one_line "${answer:0:200}")}" >>"$DIR/journal.log"; done
    if [[ "$VERB" == answer ]]; then
      [[ -d "$INBOX" ]] || die "no inbox in $DIR"
      a="$(jq -c --arg id "${ids[0]}" '.[] | select(.id == $id)' <<<"$cur")"
      f="$INBOX/$(date -u +%Y%m%dT%H%M%S)-answer-${ids[0]}.json"
      jq -n --arg at "$at" --argjson a "$a" --arg text "$answer" \
        '{at: $at, kind: "answer", board: (($a.ticket // "") | split("#")[0] // ""),
          nn: (($a.ticket // "") | split("#")[1] // null | if . == null then null else tonumber end), repo: "",
          ask: $a.id, ask_kind: $a.kind, label: $a.label, pr: ($a.pr // null), options: ($a.options // null), text: $text}' >"$f.tmp"
      mv "$f.tmp" "$f"
      echo "ANSWERED ${ids[0]} — ${f##*/}"
    else
      echo "DONE ${ids[*]}"
    fi
    ;;

  rm)
    (( $# )) || die "rm <id>..."
    cur="$(load)"
    for id in "$@"; do jq -e --arg id "$id" 'any(.[]; .id == $id)' <<<"$cur" >/dev/null || die "no ask $id"; done
    jq --args 'map(select(.id as $i | $ARGS.positional | index($i) | not))' "$@" <<<"$cur" | save
    echo "REMOVED $*"
    ;;

  *) die "$usage" ;;
esac
