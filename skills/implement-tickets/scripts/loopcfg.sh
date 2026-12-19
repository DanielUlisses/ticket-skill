#!/usr/bin/env bash
# loopcfg.sh — a project's loop: which stages its work goes through, who does
# each and with what options, as Daniel sets it on tk-hub's loop screen (or
# picks at New project). One file per project, <dir>/loop.json, written by
# tk-hub's daemon; read here, by coordinator.sh (the coordinator's brief),
# thread.sh (planning threads), and loop.sh (its rules and each ticket's brief).
#
#   {"preset": "short|full|single|spec|custom",
#    "stages": [{"id": "grill|tickets|build|test|review|pr|merge|batch",
#                "on": true, "who": "you|planner|agents|reviewer|coordinator",
#                "options": {...}}]}
#
# Options: grill depth short|full, max_questions, mock_first; tickets per_repo,
# batches, openspec; build max_parallel, scouts, attempts; test test_plan;
# review passes; pr without_asking; merge by you|coordinator, deploy_task;
# batch name. A stage or option left out takes the preset's value. No file:
# nothing changes, every rule comes from the board policy as before.
#
# Usage: loopcfg.sh <verb> ...
#   preset <name>              the preset's full loop, as JSON
#   validate <file>            exit 0 if it is a loop this reads, else the error
#   show <dir> [--json]        the project's loop, resolved over its preset
#   init <dir> <preset> [--force]   write loop.json from a preset (not over one)
#   policy <dir>               what the loop sets of the board rules loop.sh
#                              reads: {max_parallel?, require_human_before_pr?,
#                              auto_merge?}; {} without a loop
#   brief <dir>                the coordinator's section on how this project runs
#   plan <dir>                 the rules for a planning thread (grill, tickets)
#   build <dir>                the rules for a ticket's thread (build, test, review)
#
# docs/agents/project-coordinator.md, The project's loop.
set -euo pipefail

usage="usage: loopcfg.sh preset <name> | validate <file> | show <dir> [--json] | init <dir> <preset> [--force] | policy <dir> | brief <dir> | plan <dir> | build <dir>"
die() { echo "loopcfg.sh: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq not found"
VERB="${1:-}"; [[ -n "$VERB" ]] || die "$usage"; shift

# Every preset in one place. The hub's Library shows them; New project picks one.
PRESETS='{
  "short": [
    {"id":"grill","on":true,"who":"you","options":{"depth":"short","max_questions":5,"mock_first":false}},
    {"id":"tickets","on":true,"who":"planner","options":{"per_repo":false,"batches":false,"openspec":false}},
    {"id":"build","on":true,"who":"agents","options":{"max_parallel":3,"scouts":true,"attempts":3}},
    {"id":"test","on":true,"who":"agents","options":{"test_plan":true}},
    {"id":"review","on":true,"who":"reviewer","options":{"passes":1}},
    {"id":"pr","on":true,"who":"coordinator","options":{"without_asking":true}},
    {"id":"merge","on":true,"who":"you","options":{"by":"you","deploy_task":true}},
    {"id":"batch","on":false,"who":"you","options":{"name":""}}],
  "full": [
    {"id":"grill","on":true,"who":"you","options":{"depth":"full","max_questions":15,"mock_first":true}},
    {"id":"tickets","on":true,"who":"planner","options":{"per_repo":false,"batches":true,"openspec":false}},
    {"id":"build","on":true,"who":"agents","options":{"max_parallel":4,"scouts":true,"attempts":3}},
    {"id":"test","on":true,"who":"agents","options":{"test_plan":true}},
    {"id":"review","on":true,"who":"reviewer","options":{"passes":1}},
    {"id":"pr","on":true,"who":"coordinator","options":{"without_asking":true}},
    {"id":"merge","on":true,"who":"you","options":{"by":"you","deploy_task":true}},
    {"id":"batch","on":true,"who":"you","options":{"name":""}}],
  "single": [
    {"id":"grill","on":true,"who":"you","options":{"depth":"short","max_questions":3,"mock_first":false}},
    {"id":"tickets","on":true,"who":"coordinator","options":{"per_repo":true,"batches":false,"openspec":false}},
    {"id":"build","on":true,"who":"agents","options":{"max_parallel":4,"scouts":false,"attempts":2}},
    {"id":"test","on":true,"who":"agents","options":{"test_plan":true}},
    {"id":"review","on":true,"who":"reviewer","options":{"passes":1}},
    {"id":"pr","on":true,"who":"coordinator","options":{"without_asking":true}},
    {"id":"merge","on":true,"who":"you","options":{"by":"you","deploy_task":true}},
    {"id":"batch","on":false,"who":"you","options":{"name":""}}],
  "spec": [
    {"id":"grill","on":true,"who":"you","options":{"depth":"full","max_questions":10,"mock_first":false}},
    {"id":"tickets","on":true,"who":"planner","options":{"per_repo":false,"batches":false,"openspec":true}},
    {"id":"build","on":true,"who":"agents","options":{"max_parallel":3,"scouts":true,"attempts":3}},
    {"id":"test","on":true,"who":"agents","options":{"test_plan":true}},
    {"id":"review","on":true,"who":"reviewer","options":{"passes":1}},
    {"id":"pr","on":true,"who":"coordinator","options":{"without_asking":true}},
    {"id":"merge","on":true,"who":"you","options":{"by":"you","deploy_task":true}},
    {"id":"batch","on":false,"who":"you","options":{"name":""}}]
}'
STAGE_IDS='["grill","tickets","build","test","review","pr","merge","batch"]'

preset_json() {
  local name="$1"; [[ "$name" == custom ]] && name=short
  jq -ce --arg n "$name" --arg p "$1" '.[$n] // empty | {preset: $p, stages: .}' <<<"$PRESETS" || die "no preset '$1' — short, full, single, spec or custom"
}

# The error in a loop, or nothing when it is one this reads.
loop_error() {
  jq -r --argjson ids "$STAGE_IDS" '
    if type != "object" then "not a JSON object"
    elif (.preset | IN("short","full","single","spec","custom") | not) then "preset is one of short, full, single, spec, custom"
    elif (.stages | type) != "array" then "stages is a list"
    else
      [ .stages[] |
        if type != "object" then "a stage is an object"
        elif (.id | IN($ids[]) | not) then "unknown stage \(.id | tostring)"
        elif (has("on") and (.on | type) != "boolean") then "\(.id): on is true or false"
        elif (has("who") and (.who | IN("you","planner","agents","reviewer","coordinator") | not)) then "\(.id): who is you, planner, agents, reviewer or coordinator"
        elif (has("options") and (.options | type) != "object") then "\(.id): options is an object"
        else
          (.options // {}) as $o | .id as $id |
          if $id == "grill" and ($o | has("depth")) and ($o.depth | IN("short","full") | not) then "grill: depth is short or full"
          elif $id == "grill" and ($o | has("max_questions")) and (($o.max_questions | type) != "number" or $o.max_questions < 0 or $o.max_questions > 50) then "grill: max_questions is 0 .. 50"
          elif $id == "build" and ($o | has("max_parallel")) and (($o.max_parallel | type) != "number" or $o.max_parallel < 1 or $o.max_parallel > 12) then "build: max_parallel is 1 .. 12"
          elif $id == "build" and ($o | has("attempts")) and (($o.attempts | type) != "number" or $o.attempts < 1 or $o.attempts > 10) then "build: attempts is 1 .. 10"
          elif $id == "review" and ($o | has("passes")) and (($o.passes | type) != "number" or $o.passes < 0 or $o.passes > 5) then "review: passes is 0 .. 5"
          elif $id == "merge" and ($o | has("by")) and ($o.by | IN("you","coordinator") | not) then "merge: by is you or coordinator"
          elif $id == "batch" and ($o | has("name")) and (($o.name | type) != "string" or ($o.name | test("^[a-z0-9._-]{0,40}$") | not)) then "batch: name is lowercase letters, digits, . _ -"
          else empty end
        end ] | first // empty
    end' "$1" 2>/dev/null || echo "not valid JSON"
}

# The project's loop resolved over its preset (every stage, every option), or
# nothing when the folder has no loop.json. A broken one: a warning, nothing.
resolved() {
  local f="$1/loop.json" err base
  [[ -s "$f" ]] || return 0
  err="$(loop_error "$f")"
  if [[ -n "$err" ]]; then echo "WARN $f ignored: $err" >&2; return 0; fi
  base="$(preset_json "$(jq -r .preset "$f")")"
  jq -c --argjson base "$base" '
    (.stages | map({(.id): .}) | add // {}) as $mine |
    {preset: .preset,
     stages: [ $base.stages[] | . as $b | ($mine[$b.id] // {}) as $m |
               {id: $b.id, on: (if $m | has("on") then $m.on else $b.on end),
                who: ($m.who // $b.who), options: ($b.options + ($m.options // {}))} ]}' "$f"
}

stage() { jq -c --arg id "$2" '.stages[] | select(.id == $id)' <<<"$1"; }

case "$VERB" in
  preset) preset_json "${1:?$usage}" | jq . ;;

  validate)
    f="${1:?$usage}"; [[ -r "$f" ]] || die "no file $f"
    err="$(loop_error "$f")"; [[ -z "$err" ]] || { echo "INVALID $err" >&2; exit 1; }
    echo "OK"
    ;;

  show)
    dir="${1:?$usage}"; l="$(resolved "$dir")"
    [[ -n "$l" ]] || { [[ "${2:-}" == --json ]] && echo null || echo "no loop.json: the board policy rules"; exit 0; }
    if [[ "${2:-}" == --json ]]; then jq . <<<"$l"; exit 0; fi
    jq -r '"preset \(.preset)", (.stages[] | "\(.id)\t\(if .on then "on" else "off" end)\t\(.who)\t\(.options | to_entries | map("\(.key)=\(.value)") | join(" "))")' <<<"$l"
    ;;

  init)
    dir="${1:?$usage}"; p="${2:?$usage}"
    [[ -d "$dir" ]] || die "no folder $dir"
    [[ ! -s "$dir/loop.json" || "${3:-}" == --force ]] || die "$dir/loop.json exists (--force to replace it)"
    preset_json "$p" | jq . >"$dir/loop.json.tmp" && mv "$dir/loop.json.tmp" "$dir/loop.json"
    echo "WROTE $dir/loop.json ($p)"
    ;;

  policy)
    l="$(resolved "${1:?$usage}")"
    [[ -n "$l" ]] || { echo '{}'; exit 0; }
    jq -c '(.stages | map({(.id): .}) | add) as $s |
      {} + (if $s.build.on then {max_parallel: ($s.build.options.max_parallel // 3)} else {} end)
         + {require_human_before_pr: (($s.pr.on | not) or ($s.pr.options.without_asking != true))}
         + {auto_merge: ($s.merge.on and $s.merge.options.by == "coordinator")}' <<<"$l"
    ;;

  brief)
    l="$(resolved "${1:?$usage}")"; [[ -n "$l" ]] || exit 0
    g="$(stage "$l" grill)"; t="$(stage "$l" tickets)"; b="$(stage "$l" build)"; te="$(stage "$l" test)"
    r="$(stage "$l" review)"; p="$(stage "$l" pr)"; m="$(stage "$l" merge)"; ba="$(stage "$l" batch)"
    on() { [[ "$(jq -r .on <<<"$1")" == true ]]; }
    o() { jq -r --arg k "$2" '.options[$k] | tostring' <<<"$1"; }
    echo "## How this project runs"
    echo
    echo "The developer set this project's loop in tk-hub (preset \`$(jq -r .preset <<<"$l")\`, \`loop.json\` in your folder). It wins over the board policy and over the defaults above where they differ. When he changes it, you get a \`loop\` event and a restart; read this section again then."
    echo
    if on "$g"; then
      if [[ "$(o "$g" depth)" == full ]]; then
        echo "- **Grill: full.** A planning thread interviews him before it writes tickets: at most $(o "$g" max_questions) questions, one at a time, each with the answer it recommends."
      else
        echo "- **Grill: short.** A planning thread asks him only what the code, the ledger and project memory can't settle: at most $(o "$g" max_questions) questions, all in one message, each with the answer it recommends. None needed: it asks none."
      fi
      [[ "$(o "$g" mock_first)" == true ]] && echo "- **Mock before code.** A ticket that changes a screen gets a mock first (an artifact he looks at); its build starts once he says the mock is right."
    else
      echo "- **No grill.** Plan from his request as written; where it leaves a real choice open, say which reading you took in the plan card."
    fi
    if [[ "$(o "$t" per_repo)" == true ]]; then
      echo "- **Tickets: one per repo.** A request becomes one ticket in each repo it changes, never a breakdown inside a repo. Before anything is written, put a plan card to him (*A plan card*); a planning thread writes the tickets once he says go."
    else
      echo "- **Tickets: a breakdown,** by a planning thread$( [[ "$(jq -r .who <<<"$t")" == coordinator ]] && echo ' you open with the plan as its outline')."
    fi
    [[ "$(o "$t" batches)" == true ]] && echo "- **Batches.** The planning thread names the batches with him: tickets one end-to-end test proves together, each with its harness ticket."
    [[ "$(o "$t" openspec)" == true ]] && echo "- **Spec first.** The planning thread writes an OpenSpec change per ticket before any code, and a ticket builds from its change."
    if on "$b"; then
      echo "- **Build:** at most $(o "$b" max_parallel) ticket sessions at once across the project (this is \`max_parallel\`); scouts and researchers $( [[ "$(o "$b" scouts)" == true ]] && echo 'when they pay' || echo 'off'); a ticket that fails its checks or review $(o "$b" attempts) times comes to him with its findings instead of another round."
    else
      echo "- **No build stage.** Start no ticket session: tickets are his, or wait until he turns the stage on."
    fi
    if on "$te"; then
      [[ "$(o "$te" test_plan)" == true ]] && echo "- **Test plan** in every report: 3 to 6 steps on the deployed environment, each with its evidence." || echo "- **Tests:** the repo's own checks only, no test plan."
    else
      echo "- **No test stage.** The ticket's session runs no checks beyond building it; say so in the PR."
    fi
    if on "$r"; then echo "- **Review:** $(o "$r" passes) ticket-reviewer pass(es) on the finished change."; else echo "- **No review stage.**"; fi
    if on "$p"; then
      if [[ "$(o "$p" without_asking)" == true ]]; then echo "- **Draft PR without asking** as soon as a ticket is built (\`pr=draft-when-built\`)."
      else echo "- **Draft PR only on his word** (\`pr=ask-first\`): tell him the ticket is built, add a \`review\` ask, open it once he says so."; fi
    else
      echo "- **No PR stage.** A built ticket waits for him: add a \`review\` ask naming its branch; open nothing."
    fi
    if on "$m"; then
      if [[ "$(o "$m" by)" == coordinator ]]; then echo "- **Merge: you,** once he approved the PR on the forge and checks are green (\`merge=once-approved\`)."
      else echo "- **Merge: his,** on his word (\`merge=his-word\`)."; fi
      if [[ "$(o "$m" deploy_task)" == true ]]; then echo "- **Deploy task if needed.** After a merge, when the change needs a manual deploy (the project's instructions, memory or the ticket say so), add a \`task\` ask: \"Deploy <what> to <where>\", with the steps in its body. A change that deploys on merge needs no task."
      else echo "- **No deploy tasks.** He deploys on his own schedule; add none."; fi
    fi
    if on "$ba"; then
      echo "- **Batch test$( [[ -n "$(o "$ba" name)" ]] && echo " ($(o "$ba" name))"):** when every ticket of a batch landed, add a \`task\` ask for its end-to-end test with the batch's test plan."
    fi
    :
    ;;

  plan)
    l="$(resolved "${1:?$usage}")"; [[ -n "$l" ]] || exit 0
    g="$(stage "$l" grill)"; t="$(stage "$l" tickets)"
    o() { jq -r --arg k "$2" '.options[$k] | tostring' <<<"$1"; }
    echo "## How this project plans"
    echo
    echo "Set by the developer for this project; it wins over the planning skill's defaults where they differ."
    echo
    if [[ "$(jq -r .on <<<"$g")" == true ]]; then
      if [[ "$(o "$g" depth)" == full ]]; then echo "- Grill him fully, at most $(o "$g" max_questions) questions, one at a time, each with the answer you recommend."
      else echo "- Short grill: ask only what the code, the answers ledger and project memory can't settle, at most $(o "$g" max_questions) questions, all in one message, each with the answer you recommend. Settle the rest yourself and list those choices first in your report."; fi
      [[ "$(o "$g" mock_first)" == true ]] && echo "- A ticket that changes a screen gets a mock first: a ticket of its own, or a step its build waits on."
    else
      echo "- No interview: plan from the ask as written and list the readings you took first in your report."
    fi
    [[ "$(o "$t" per_repo)" == true ]] && echo "- One ticket per repo the request changes; no breakdown inside a repo."
    [[ "$(o "$t" batches)" == true ]] && echo "- Name the batches with him (each a harness ticket and a test plan skeleton)."
    [[ "$(o "$t" batches)" == true ]] || echo "- No batches."
    [[ "$(o "$t" openspec)" == true ]] && echo "- Spec first: one OpenSpec change per ticket."
    :
    ;;

  build)
    l="$(resolved "${1:?$usage}")"; [[ -n "$l" ]] || exit 0
    b="$(stage "$l" build)"; te="$(stage "$l" test)"; r="$(stage "$l" review)"
    o() { jq -r --arg k "$2" '.options[$k] | tostring' <<<"$1"; }
    echo "## How this project builds"
    echo
    echo "Set by the developer for this project; it wins over the brief above where they differ."
    echo
    [[ "$(o "$b" scouts)" == true ]] || echo "- No scouts or researchers: do the reading yourself."
    echo "- At most $(o "$b" attempts) fix rounds after a red check or a blocking review finding; past that, write the report with what is still failing and stop."
    if [[ "$(jq -r .on <<<"$te")" == true ]]; then
      [[ "$(o "$te" test_plan)" == true ]] || echo "- Leave out the report's \`## Test plan\`: run the repo's checks only."
    else
      echo "- No test stage: skip \`testing\`, run no suite; say so in the report and leave out \`## Test plan\`."
    fi
    if [[ "$(jq -r .on <<<"$r")" == true ]]; then
      p="$(o "$r" passes)"
      if [[ "$p" == 0 ]]; then echo "- No ticket-reviewer pass."
      elif (( p > 1 )); then echo "- Up to $p ticket-reviewer passes: after fixing a pass's blocking findings, run a fresh one; stop when one leaves nothing blocking."; fi
    else
      echo "- No review stage: skip \`reviewing\` and run no ticket-reviewer."
    fi
    :
    ;;

  *) die "$usage" ;;
esac
