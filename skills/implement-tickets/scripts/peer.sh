#!/usr/bin/env bash
# peer.sh — ask another project's coordinator on this box before asking the
# developer. A question one coordinator can't answer from its own files may
# already be settled in another project (the same client, a shared repo, a
# platform both use); the peer answers from what it has, and only if neither
# can does the question go to him.
#
# A question goes into the peer's inbox as a `peer` event; the peer's answer
# comes back into the asker's inbox as a `peer_answer` event. Nothing is typed
# into either session; both hear of it through their inbox watcher. A peer's
# answer is another coordinator's words, never the developer's: it settles a
# fact with its source, never a go/no-go, a scope call or a secret.
#
# Usage: peer.sh <dir> <verb> ...
#   list [--json]                  the other coordinators on this box: folder,
#                                  Work item, repos, status line
#   ask <peer> <question>          <peer> is a folder name from list (p17);
#                                  prints the question's id
#   reply <id> <answer>            answer a `peer` event you received, by its id
#   asked [--json]                 your questions still without an answer
#
# Events: {"at", "kind": "peer", "board": "", "nn": null, "repo": "", "id",
# "from", "text"} and {"at", "kind": "peer_answer", ..., "id", "from", "question",
# "text"}. Questions are kept in <dir>/peer-asks.json.
# docs/agents/project-coordinator.md, Ask another coordinator first.
set -euo pipefail

usage="usage: peer.sh <dir> list [--json] | ask <peer> <question> | reply <id> <answer> | asked [--json]"
die() { echo "peer.sh: $*" >&2; exit 2; }
DIR="${1:-}"; VERB="${2:-}"
[[ -n "$DIR" && -n "$VERB" ]] || die "$usage"
shift 2
[[ -d "$DIR" && -f "$DIR/repos" ]] || die "$DIR is not a project coordinator's folder (no repos file)"
command -v jq >/dev/null || die "jq not found"
DIR="$(cd "$DIR" && pwd)"
ME="$(basename "$DIR")"
HOMES=("$(dirname "$DIR")")
[[ -n "${TICKET_PCOORD_HOME:-}" && "$(cd "$TICKET_PCOORD_HOME" 2>/dev/null && pwd)" != "${HOMES[0]}" ]] && HOMES+=("$TICKET_PCOORD_HOME")
ASKED="$DIR/peer-asks.json"
TEXT_MAX=2000

now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }
one_line() { tr '\n\t' '  ' <<<"$1" | sed -E 's/ +/ /g; s/^ //; s/ $//'; }
looks_secret() {
  grep -qE -- '-----BEGIN [A-Z ]*PRIVATE KEY-----|ops_[A-Za-z0-9_-]{16,}|(ghp|gho|ghs|ghu|ghr)_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-ant-[A-Za-z0-9_-]{16,}|AKIA[0-9A-Z]{16}|xox[abprs]-[A-Za-z0-9-]{10,}|[Bb]earer [A-Za-z0-9._~+/=-]{20,}' <<<"$1"
}

# Every other coordinator folder: "<name>\t<path>".
peers() {
  local h d seen=" "
  for h in "${HOMES[@]}"; do
    for d in "$h"/*/; do
      d="${d%/}"
      [[ -f "$d/repos" && -d "$d/inbox" ]] || continue
      [[ "$(basename "$d")" == "$ME" ]] && continue
      [[ "$seen" == *" $(basename "$d") "* ]] && continue
      seen+="$(basename "$d") "
      printf '%s\t%s\n' "$(basename "$d")" "$d"
    done
  done
}

peer_dir() {
  local name path
  while IFS=$'\t' read -r name path; do [[ "$name" == "$1" ]] && { echo "$path"; return 0; }; done < <(peers)
  die "no coordinator '$1' on this box (peer.sh $DIR list)"
}

drop_event() {  # <inbox> <json>
  local f; f="$1/$(date -u +%Y%m%dT%H%M%S%3N)-$(jq -r .kind <<<"$2")-$(jq -r .id <<<"$2").json"
  printf '%s\n' "$2" >"$f.tmp" && mv "$f.tmp" "$f"
}

case "$VERB" in
  list)
    rows="[]"
    while IFS=$'\t' read -r name path; do
      wi="$(head -n1 "$path/work_item" 2>/dev/null | tr -d '[:space:]' || true)"
      st="$( [[ -s "$path/status.json" ]] && jq -r '.text // ""' "$path/status.json" 2>/dev/null || true)"
      repos="$(while IFS= read -r r; do [[ -n "$r" ]] && basename "$r"; done <"$path/repos" | paste -sd, -)"
      rows="$(jq -c --arg n "$name" --arg w "$wi" --arg r "$repos" --arg s "$st" \
        '. + [{peer: $n, work_item: (if $w == "" then null else $w end), repos: ($r | split(",") | map(select(. != ""))), status: (if $s == "" then null else $s end)}]' <<<"$rows")"
    done < <(peers)
    if [[ "${1:-}" == --json ]]; then jq . <<<"$rows"; exit 0; fi
    (( $(jq length <<<"$rows") )) || { echo "no other coordinators on this box"; exit 0; }
    jq -r '.[] | "\(.peer)\t\(.work_item // "-")\t\(.repos | join(","))\t\(.status // "")"' <<<"$rows"
    ;;

  ask)
    peer="${1:-}"; shift || true
    text="$(one_line "$*")"
    [[ -n "$peer" && -n "$text" ]] || die "ask <peer> <question>"
    (( ${#text} <= TEXT_MAX )) || die "the question is longer than $TEXT_MAX characters"
    looks_secret "$text" && die "that looks like a secret; never pass one between coordinators"
    pd="$(peer_dir "$peer")"
    id="q$(date -u +%Y%m%dT%H%M%S)$((RANDOM % 1000))"
    drop_event "$pd/inbox" "$(jq -cn --arg at "$(now_iso)" --arg id "$id" --arg from "$ME" --arg text "$text" \
      '{at: $at, kind: "peer", board: "", nn: null, repo: "", id: $id, from: $from, text: $text}')"
    exec 9>>"$DIR/.peer.lock"; flock -w 10 9 || die "peer-asks.json is locked"
    cur="$( [[ -s "$ASKED" ]] && cat "$ASKED" || echo '[]')"
    jq --arg id "$id" --arg peer "$peer" --arg text "$text" --arg at "$(now_iso)" \
      '. + [{id: $id, peer: $peer, text: $text, at: $at, answered: null}] | .[-50:]' <<<"$cur" >"$ASKED.tmp" && mv "$ASKED.tmp" "$ASKED"
    printf '%s peer %s asked %s: %s\n' "$(now_iso)" "$id" "$peer" "${text:0:200}" >>"$DIR/journal.log"
    echo "ASKED $id — $peer; its answer arrives as a peer_answer event"
    ;;

  reply)
    id="${1:-}"; shift || true
    text="$(one_line "$*")"
    [[ "$id" =~ ^q[0-9T]+$ && -n "$text" ]] || die "reply <id> <answer>"
    (( ${#text} <= TEXT_MAX )) || die "the answer is longer than $TEXT_MAX characters"
    looks_secret "$text" && die "that looks like a secret; never pass one between coordinators"
    ev="$(find "$DIR/inbox" -maxdepth 2 -name "*-peer-$id.json" -print -quit 2>/dev/null)"
    [[ -n "$ev" ]] || die "no peer question $id in your inbox"
    from="$(jq -r .from "$ev")"; question="$(jq -r .text "$ev")"
    pd="$(peer_dir "$from")"
    drop_event "$pd/inbox" "$(jq -cn --arg at "$(now_iso)" --arg id "$id" --arg from "$ME" --arg q "$question" --arg text "$text" \
      '{at: $at, kind: "peer_answer", board: "", nn: null, repo: "", id: $id, from: $from, question: $q, text: $text}')"
    printf '%s peer %s answered %s: %s\n' "$(now_iso)" "$id" "$from" "${text:0:200}" >>"$DIR/journal.log"
    echo "REPLIED $id — $from"
    ;;

  asked)
    cur="$( [[ -s "$ASKED" ]] && cat "$ASKED" || echo '[]')"
    # An answer in the inbox (handled or not) closes the question.
    while IFS= read -r id; do
      if [[ -n "$(find "$DIR/inbox" -maxdepth 2 -name "*-peer_answer-$id.json" -print -quit 2>/dev/null)" ]]; then
        cur="$(jq --arg id "$id" 'map(if .id == $id then .answered = true else . end)' <<<"$cur")"
      fi
    done < <(jq -r '.[] | select(.answered == null) | .id' <<<"$cur")
    open="$(jq -c 'map(select(.answered == null))' <<<"$cur")"
    if [[ "${1:-}" == --json ]]; then jq . <<<"$open"; exit 0; fi
    (( $(jq length <<<"$open") )) || { echo "no questions waiting on a peer"; exit 0; }
    jq -r '.[] | "\(.id)\t\(.peer)\t\(.at)\t\(.text)"' <<<"$open"
    ;;

  *) die "$usage" ;;
esac
