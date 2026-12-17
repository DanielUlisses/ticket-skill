# The short loop

A board the project coordinator runs on its own, through the box runner (`devbox-run`, from devboxes),
with no board session, no `tk.sh` state machine, no gates, no launchers, no Herdr and no PR creator.
Why: [ADR 0012](../adr/0012-the-short-loop.md). The coordinator's instructions for it:
`skills/implement-tickets/templates/short-loop-section.md`.

## Turning a board over

```
cd <repo> && skills/implement-tickets/scripts/loop.sh adopt <board>     # writes .scratch/<board>/loop
```

From then on `tk.sh` refuses to act on it (launch, resume, pr, merge, answer, …) and the coordinator's
next start carries the short-loop section and may run `loop.sh` without a prompt. Delete the file to give
the board back to the old loop; nothing else changes. With tk-hub driving the board, turn its
`night_shift` off, or the hub keeps trying launches the board refuses.

`adopt` refuses while a ticket's `**Agent:**` is still a Herdr agent (`herdr agent list`): once marked,
tk.sh would refuse that agent's PR and merge, and in place (`~/work`) its worktree is this loop's own
path, so the ticket would read `stopped` and a start would put a second agent in it. Let it finish or close
it, then adopt; `--force` adopts anyway. After `adopt`, and in `status`, a ticket whose old agent still
runs reads `elsewhere`.

`loop.sh take <board> <NN>` takes over a ticket the old loop left mid-work once its agent is gone: a start
in its worktree as it stands (the `stopped` path), told that the old loop's phase and report files aren't
its own. The old conversation is not resumed: its brief names the old loop's files and gates, and with the
agent user on its transcript is another user's. A ticket in review needs nothing: the loop reads its PR.

`loop.sh start` writes the ticket's run-state lines as `tk.sh` does (`**Status:** in-progress`,
`**Branch:**`, `**Worktree:**`, …, no `**Agent:**`), so if the board goes back to the old loop,
`tk.sh resume` reads the ticket as in progress with its agent gone and picks it up.

For the pilot, the board runs in a separate clone with only its files copied in, so an old-loop agent
can't share a worktree with a new one (`loop.sh` ignores a copied `**Worktree:**` line and works beside
its own checkout, `../<repo>--<branch>`).

With the box's agent user on (`agent_user`, `lib/ticket-agent.sh`), `loop.sh start` prepares the
worktree for it (`agent_prepare_worktree`: group `tkwork`, git metadata not writable), puts the brief,
report and questions files in the shared state dir (`agent_state_file`, linked from the ticket's
directory, where the loop reads them) and starts the session with the runner's `--agent`, which runs
claude as `<user>-agent` through devboxes' wrapper (needs devbox-run with `--agent`, devboxes #64). The
brief gets the agent-user note. Off, sessions run as the box user, as before.

## States

A ticket that has landed (its branch is in the base by git, or a merged PR from it, asked of the forge here and of the runner's `status --pr`) is `done`, and `status` then records the one fact other boards need: `**Status:** resolved — merged into <base> as <sha or PR> on <date>` in the ticket file, as `tk.sh resolve` writes it, because a cross-repo blocker (`<repo>:<NN>`) is read from that line. It also stops the ticket's finished session (`devbox-run stop`), unless that session is still working.

Derived on every call, in this order: `dropped`, `done` (the ticket says resolved, or the branch landed),
`yours` (`**Owner:** me`), `blocked` (a `Blocked by` ticket not done, cross-board refs included), `elsewhere` (in progress in another checkout: its `**Worktree:**` exists there, or its branch is nowhere here),
`approved` / `changes` / `review` (an open PR, by its review; GitHub's latest reviews when no rule makes
`reviewDecision` say), `working` (the runner session is working, or its turn ended while a subagent it started still runs: the pane footer names one, or a subagent transcript changed in the last two minutes), `asking` (a blocking question with no
answer), `built` (a report beside real work: changes or commits), `idle` (a live session at its prompt
with no report), `stopped` (a worktree or branch, no live session), `ready`.

### Stages

A working ticket says what it is doing. Its session writes one word to `stage` beside its report
(`{{STAGE_FILE}}` in `templates/thread-prompt.md`, a shared copy with the agent user on) as it
moves: `implementing` (building), `testing` (running the repo's checks),
`reviewing` (`ticket-reviewer`), `fixing` (a fix round; `testing` and `reviewing` follow again). A stage
counts while it is newer than the report: the report is saved after the last stage, so a newer report
means the round is over, and a stage written after it is a new round (that report is the last one's, so
the ticket is not `built` on it). `start` clears the file with the report.

`status` prints a working ticket as `working:<stage>` and its why as `working: testing` (plus "a
subagent still runs in the background" when the turn ended but one didn't); `--json` carries `stage`
(null when none) and `busy` (the session or a background subagent still runs). `idle` and `stopped` name
the stage they stopped in. Only `built` is finished: the coordinator's brief says a working ticket is never
called finished, and `loop.sh pr` refuses while the session is `busy`, a background subagent included.

`loop.sh status <board> --json` gives `{board, repo, base, forge, max_parallel, policy, running, next, tickets}`
(`running` and `running_sessions`: the project's sessions holding a `max_parallel` slot; each ticket's `slot` says whether it holds one);
each ticket carries its state, stage, busy, why, branch, worktree, session, PR, report and questions paths. It is
what the new daemon reports to the hub.

## Watching

No daemon writes events for a short-loop board. The coordinator's inbox watcher (`coordinator-inbox.sh wait`)
runs `loop.sh -C <repo> watch <board> --inbox <folder>/inbox` on each of its project's short-loop boards every
`TICKET_PCOORD_LOOP_POLL_S` seconds (default 120), and the events land in the inbox like the daemon's. `watch`
derives every ticket as `status` does and compares with the last pass (`seen.json` beside the tickets' files: a
notification cursor, not ticket state; deleting it only makes the next pass record again):

| Event | When |
|---|---|
| `start` | a ticket becomes `ready` from `blocked`, or a new ticket appears `ready` |
| `built` | it becomes `built`, or its report is rewritten while `built` |
| `question` | its count of open blocking questions rises |
| `idle` | `idle` two passes in a row |
| `resume` | `stopped` two passes in a row, coming from working, idle, asking or built |
| `changes`, `approved` | the PR's review says so |
| `checks` | a check on the open PR turned red since the last pass (its names in the text); one already red is not repeated |
| `comment` | the open PR has more comments than last pass (conversation, inline and, on GitHub, reviews with a body; GitHub's REST counts, Azure's PR threads). A count the forge would not give keeps the old one |
| `fixed` | a newer report while the PR is in `review` or `changes` |
| `landed` | `done` from anything but dropped |
| `message` | a thread added a message to its `messages.json` (below) |

`watch` runs from the coordinator's watcher and, since 2026-11-28, from tk-slim on every pass
(`coordinator-inbox.sh tick`), so events are written whether or not the session keeps its watcher.

When the line is down, `watch` waits instead of asking (2026-12-10: a day-long fibre outage, and the house DNS saw
about a million queries an hour, `dev.azure.com` on top). Before deriving, it looks up the remote's host once
(`TICKET_NET_CHECK`, default `getent hosts`); a host that doesn't resolve, or whose forge lookup fails, is paused for
every board and repo on the box (`~/.local/state/ticket-skill/.net/<host>.json`): 1 minute, doubling to 15
(`TICKET_NET_BACKOFF_MIN_S`, `TICKET_NET_BACKOFF_MAX_S`), with jitter. While paused, `watch` prints
`PAUSED <board> — <why>; next try at <time>`, exits 0 and asks nothing of git or the forge; the first pass that gets
through clears the pause. devboxes' `devbox-run status --pr` and tk-slim's coordinator upkeep pause the same way.

Threads talk to each other through it. Each thread's brief (`templates/thread-prompt.md`, *The other threads*)
lists the board's other open tickets as it started, and a thread that depends on another appends
`{"to": "<NN>|coordinator", "text": …}` to its own `messages.json` (beside its report; a shared copy with the agent
user on). A pass delivers each new entry into the target's session through `tk-relay` (the slim daemon's,
`TICKET_RELAY` overrides) with `TK_RELAY_FROM` set to the sender's session, as `Thread NN (<title>): …`, so the hub
shows it on both threads; without tk-relay it falls back to `devbox-run say` under the same first line,
`[relay from <session>]`, which only the receiver's thread shows. `loop.sh say` and `answer` relay the same way, the
sender being the session whose folder the caller runs in (the coordinator's, before `-C`). A pass hands every one to the coordinator as a `message` event saying whether it was
delivered (a target with no live session, or at a dialog, is not: the coordinator passes it on). `seen.json` counts
each file's entries, so a message goes once; a fresh start keeps the old file aside and counts from zero. No thread
ever edits another's worktree.

The first pass on a board records only. A pass whose `devbox-run status` or forge listing failed records and
sends nothing (exit 3), since a failed lookup reads as "no session" or "no PR"; the watcher notes a failure in
`journal.log` at most hourly. One pass per board at a time (`flock`). The runner is asked once per pass for
every session, not once per ticket.

## The coordinator under the runner

`coordinator.sh --runner <project>` starts the coordinator as the runner session `pc-<project>` in its folder:
detached, no Herdr, no terminal, the folder-trust dialog answered and the first prompt typed in by the runner.
`--runner --resume` resumes its conversation with a note to start the inbox watcher again; a reboot brings it
back through devboxes' `devbox-run-resume.service` (no note: the inbox hook then reminds it, on his next
message, that the watcher is not running). Nothing recycles it. The inbox hook goes in the folder's
`.claude/settings.local.json`, not `--settings`, because the runner gives a command that passes its own
`--settings` none of its hooks (turn, notice, session id after `/clear`). `--json --runner` prints what tk-hub's
slim daemon needs to start it itself: `{project, dir, prompt, session, resume_note, args}`.

## Files

Per ticket, outside the repo: `~/.local/state/ticket-skill/<repo>/loop/<board>/<NN>/` holds `brief.md`
(the rendered `templates/thread-prompt.md`), `report.md` and `questions.json`. A start moves an earlier
report and questions aside (answered questions are kept). Answers still go to the ticket's `## Answers`
and the repo's answers ledger.

## The board's rules

Read from the board policy (`tk.sh policy`'s layers: box, repo, board; see `policy.md`), which the
hub's Project settings writes on each of a project's boards through `tk.sh policy-set`. `loop.sh
status` prints them as one `RULES` line, `--json` as `policy`:

| Key | The short loop |
|---|---|
| `max_parallel` | ticket sessions live at once across the project (every repo in its coordinator's `repos` file, and the board's own): every live session in a ticket worktree holds a slot (`idle`, `asking`, `built` too) except one waiting at its prompt on an open PR, as the hub's Working column counts them. `loop.sh start` refuses past it (`NOT STARTED`, exit 22) unless `--over-cap "<his words>"`; `status` prints `RUNNING n of N` |
| `require_human_before_pr` | `true`: `loop.sh pr` opens a new PR only with `--his-word`. Unlike `tk.sh`, unset is `false`: the short loop's own rule is a draft PR as soon as a ticket is built, waiting on his review |
| `auto_merge` | `true`: the coordinator merges an approved PR (green checks, no conflict) without waiting for his word. `loop.sh merge` still refuses anything not approved |
| `skills` | `loop.sh start` links each catalog skill (`/opt/skills`) into the worktree's `.claude/skills/`, git-excluded, and records them on the ticket's `**Skills:**` line |
| `mcp` | `loop.sh start` loads the board's MCP servers in the thread: `--env TICKET_MCP=<names>` to the runner with the agent user on (devboxes' wrapper adds the agent's own `--mcp-config` files), else `--mcp-config` on the box user's files; one not on the box is skipped with a `WARN` |
| `forge`, `base_branch` | as for `tk.sh` |

`usage_gate_pct` (default 90) is the line `status` prints the box's quota against (*Quota*, below); the
coordinator starts nothing new at or over it. `night_shift`, `autonomy`, `fix_rounds` and `synthesis`
belong to tk-hub's old scheduler: nothing in the short loop reads them, and the slim daemon reports them off.

## Offline boards

A board with an `offline` file names the box that runs it. There `loop.sh publish <board>` copies its ticket files to a bridge repo on every watcher pass; on any other box `status` and `watch` read the ticket files as they stand and every other verb refuses. See [bridge.md](bridge.md).

## Settings

`TICKET_RUNNER` (default `devbox-run`), `TICKET_PR_REVIEWER` (the reviewer requested on the draft PR;
GitHub refuses the PR's own author), `TICKET_PR_ASSIGNEE` (GitHub, default `@me`),
`TICKET_LOOP_PERMISSION_MODE` (default `bypassPermissions`; commit, push, stash, reset, rebase, checkout,
switch and gh/az PR commands stay disallowed). The session runs on the ticket's
Suggested model and effort (or `--model`/`--effort`) and builds the ticket itself; it gets
`ticket-reviewer` on `TICKET_REVIEW_*` (`_UNTESTED` for a Seams `None` ticket) as its one fixed check,
and `ticket-scout`/`ticket-researcher` to use when they pay. No implementer, tester or criteria-checker
subagents, and no coordinator model, on the short loop (`TICKET_COORD_*` is the old loop's).

### Brief: a goal, not a script

The ticket brief gives the goal, what *done* means (criteria met with evidence, the repo's checks
green, the reviewer's final pass with nothing blocking, at most two fix rounds) and the boundaries the
hub relies on (stage word, report, questions and messages files), and leaves the how to the session.
It also says when it started and the box's quota at that moment, and that there is no time or token
budget: a usage limit pauses the session, and the coordinator resumes it after the reset.
(2026-12-12, from a review against Anthropic's harness guidance: mandatory delegation to fixed
sub-agent roles, intermediate review steps and repeated rules cost tokens without catching more.)

### Quota

`status` prints `QUOTA 5h 62% (resets Sat 19:00) · 7d 30% (resets Thu 08:00) — gate 90%`: the newest
rate limits any runner session's status line recorded (devboxes' `devbox-run status`, one account per
box), against the policy's `usage_gate_pct`; `--json` carries `quota` (`five_hour`, `seven_day`, each
`used_percentage`, `resets_at` in UTC and `resets_local`; null when no session reported one). The
coordinator starts nothing new while a window is at or over the gate, and resumes a ticket a limit
stopped after the reset. `start` itself does not refuse on quota.

## Checking it

No suite: exercise it on a throwaway repo with a fake `devbox-run` and `gh` on PATH (the PR that added
it lists the runs).

## Tidying a finished ticket

Each `watch` pass also tidies what a `done` or `dropped` ticket left on the box (`tidy_finished`): a
session at its prompt is stopped and a stopped one forgotten (`devbox-run forget`); the worktree goes
(`git worktree remove`) only when `git status` shows nothing in it, and the local branch only when every
commit on it is on a remote ref or the base, or all its changes are in a commit on the base (a squash
whose branch the forge deleted). Anything else is kept, never forced, and named in
`<state>/loop/<board>/leftovers.json`, which tk-slim reports as `health.leftovers` and tk-hub raises as one
item per box. The ticket's own files beside its report go `TICKET_LOOP_KEEP_DAYS` (default 7) days after
its worktree; `TICKET_LOOP_TIDY=0` turns tidying off. Until 2026-11-28 only the session was stopped, and
every landed ticket's worktree stayed.

A thread relays at most `TICKET_LOOP_RELAY_MAX` messages (default 6) an hour to other threads; past that
they reach the coordinator only, held as a likely loop.
