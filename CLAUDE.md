## Agent skills

### Issue tracker

Issues and specs live as GitHub issues in `DanielUlisses/ticket-skill`, managed via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Domain docs

Single-context layout: `CONTEXT.md` + `docs/adr/` at the repo root (created lazily by `/domain-modeling` when needed). See `docs/agents/domain.md`.

### Project memory

Each repo may keep a `.scratch/project-memory.md` (gitignored, never committed, read from the main checkout; ADR 0006) — short, factual, hand-curated — which every ticket launcher folds into the brief it sends, so a ticket starts knowing the repo. Agents report durable lessons under `## Remember` and never write to the file; what the repo remembers is the developer's call. Absent is a supported state. See `docs/agents/memory.md`.

### Shared shell library

The worktree/tab/agent mechanics and the repo-root/base-branch resolution the skills' scripts share live in `lib/ticket-*.sh`, sourced — never executed — by both `launch.sh` scripts and by `/sweep-tickets`' `sweep.sh`. A skill installs as a self-contained directory, so `install.sh` puts these one level up, as `~/.claude/skills/ticket-*.sh`, the same place `config/models.env` lands. See `docs/agents/launcher.md`.

### Agent accounts

Which Claude subscription a ticket bills to is chosen per launch (`--account`, or
`TICKET_ACCOUNT`), by linking the worktree directory with `claude-acc`. No account named
means no link is written and the worktree inherits the developer's own — today's behaviour,
now reported and verified rather than assumed. See `docs/agents/accounts.md`.

### Agent user

Off by default. With the box's agent user on (devboxes' `agent_user: true` writes `agent_user` into the box policy; `TICKET_AGENT_USER` overrides, empty is off), ticket agents and helpers run as `<user>-agent` through a root-owned wrapper (`sudo -n -u <user>-agent /usr/local/libexec/tk-agent-claude`, reached by a `claude` shim on the pane's PATH): its worktree's files are group `tkwork` and writable, git metadata never; its report, phase and questions files live in `/var/lib/tk-agent/<user>/`, linked from the usual paths; its config root is its own per account; the board's scripts run git with no repo hooks, Cursor runs outside the worktree and `ticket-merger` runs checks as the agent. All of it is `lib/ticket-agent.sh`. See `docs/adr/0011-ticket-agents-as-their-own-user.md` and `docs/agents/accounts.md`, Agent user.

### Agent models

Fourteen roles, configured once in `config/models.env`: the **implementer**, whose model and effort vary per ticket (its `**Suggested model:**` / `**Suggested effort:**` lines, the launch question, `--effort`); and fixed ones — each ticket's **coordinator** (`opus @ low`), the **reviewer** (`opus @ medium`, `high` for a ticket nothing can test — Seams `None`, e.g. Terragrunt) — or, for a document ticket, the **doc reviewer** (`opus @ medium`) — the Haiku swarm of **testers**, **scouts**, **researchers** and **criteria checkers**, and on the board side the **board** session itself (`haiku @ low`), the **project coordinator** session (`sonnet @ medium`, `tkc <project>`; not the per-ticket coordinator) and the **threads** it opens for discovery and troubleshooting (`opus @ medium`, `thread.sh`; both per project from tk-hub's Project settings), the **merger** (`sonnet @ medium`), the **PR creator** (`sonnet @ low`) and the **retro** (`sonnet @ medium`). Every launch redefines the `ticket-*` subagents through `claude --agents` with those values, so the `agents/*.md` frontmatter is only a fallback kept in step. See `docs/agents/models.md` for the roster and the checklist for bumping a model, and `docs/adr/0002-model-tiers-and-agent-roster.md` for why each role sits where it does.

### Planner and board sessions

A feature runs in two sessions, not one. `/ticket` is the **planner** — grilling and breakdown, on the model that judgement needs — and ends by printing the command that starts the **board** session — `skills/implement-tickets/scripts/board.sh <board>`, never run inside the planning session. The board runs on Haiku (`TICKET_BOARD_*`) with a small prompt and few tools, because every check is a script (`tk.sh`: digest, launch, the five merge gates, resolve, relay). It launches waves, merges on the developer's word, sends `ticket-merger` (Sonnet — a merge commit only, after approval) on a conflict and opens PRs when asked with `tk.sh pr` — the **Cursor CLI** writes the commit message and body (the `pr` skill; no Claude tokens), `TICKET_PR_RUNNER=claude` sends `ticket-pr-creator` (Sonnet) instead — every commit and push going through a guarded script, and no commit or PR body carrying a `Co-authored-by` or other attribution, nor an internal ticket number ("ticket 05": the client reads it; the Jira id and upstream PRs only — `pr-open.sh` refuses one) (ADR 0005 §9) — merges the PR on the forge (never a local merge), opens, gates and merges PRs on GitHub (`gh`) or Azure DevOps (`az` + the `azure-devops` extension) — picked from the remote URL, `TICKET_FORGE` overrides (`none` = git log only, no forge calls, the developer merges on the forge; `tk.sh push` commits and pushes a ticket's branch through the same guarded path, without a PR), ADR 0005 §7; a remote on any other host (a bare SSH repo, Gitea, a NAS) is detected as `none` and, like no remote, puts the repo in **local mode** (`local_mode`: `tk.sh merge`/`gates`/`ready` take the local path, `pr`/`push` refuse, the base is never pushed), and `tk.sh export`'s `merge_mode` (`pr`|`push`|`local`) is the one answer tk-hub reads — relays messages, opens a live Trello-style status board in a `tickets` tab (`tk.sh view`, a script — no model), and closes the board with `ticket-retro` — mattpocock's `retro` over the tickets' reports and transcripts, proposing project-memory, environment and skill (`S` ids, for the skills catalog) changes, saved by `tk.sh retro-save`; the developer marks them by id and `tk.sh retro-apply` regenerates `.scratch/<board>/retro-results.md` (see `docs/agents/retro.md`) — before `/sweep-tickets`. The planner's last act is writing `.scratch/<board>/.planned` (its done marker, a `/ticket rescope` too): tk-hub's daemon then closes the grilling session, frees the repo and files the board under the project holding the repo. See `docs/adr/0003-planner-and-board-sessions.md` and `docs/adr/0004-haiku-board-session.md`.

### Commands and aliases

`tk.sh help` is the one command reference — what to type in the board session (`help` there prints it verbatim), the status board's keys, and the shell aliases. `install.sh` installs the aliases as `~/.claude/skills/ticket-aliases.sh` (`tkb` start a board, `tkv` watch it, `tkd` digest, `tkr` ready, `tkg` gates, `tks` show, `tkp` open a PR, `tkpu` push without one, `tkc` start a project coordinator, `tkuse` set the shell's board, `tkhelp`) and adds one guarded line to `~/.bashrc` to load them — `TICKET_NO_BASHRC=1` skips that, `TICKET_BASHRC` names another rc file.

### Document tickets

Document tickets run on the board (ADR 0007). `/ticket` plans them (it grills the content and writes `**Kind:** doc` with an `## Outline`, plus `**Doc type:** ead|tdd|hlr|other`); `**Kind:**` is an open list (`TICKET_KINDS` in `board-lib.sh`), no line is `code`, and an unknown kind is refused. A board ticket with `**Kind:** doc` makes `tk.sh launch` start `/ticket`'s unattended doc brief (`templates/ticket-doc-prompt.md` — no interview: the `## Outline` is the plan, open questions become marked assumptions listed first in the hand-off; draft → `humanizer` → `ticket-doc-reviewer` → the seams line's validator → criteria) on a `docs` branch, reviewed at `TICKET_DOC_REVIEW_*` whatever its seams line says. `tdd`/`hlr` are pythian-docs documents (`TICKET_PDOCS_DIR`, default `~/work/pythian-docs`): the Outline becomes Markdown chapters in the worktree's `<type>/` document folder, `pdocs check` is the validator, `pdocs pdf` the artifact the reviewer reads with the chapters — no HTML; the ticket's repo is a client repo under pythian-docs' `clients/`, since `pdocs` only builds inside its checkout (`docs/agents/doc-tickets.md`). `ead` is checked, not bundled: the installed skill and its `check_ead.py` under `~/.claude/skills`. Either missing: one `WARN` and the generic brief. In local mode (ADR 0008) — no remote, or a remote that isn't GitHub or Azure DevOps — `tk.sh merge` is a local `--no-ff` merge for every kind (four local gates, plus a fifth with a remote: the local base not behind `<remote>/<base>`; nothing pushed, the base included; a doc ticket must name a validator, since `tests=none` fails the checks gate); with no remote every launcher branches from the local base. The status board and tk-hub don't change. `/small-ticket --doc` still works but is frozen (no new features): one ad-hoc document ticket, scoped with the developer in plan mode (ADR 0005 §3). `TICKET_DRY_RUN=1` renders a launch's prompt and summary and starts nothing. See `docs/adr/0007-doc-tickets-on-the-board.md`.

### Session launch settings

The implementer's model and its effort a session's tickets run on are asked **once**, at its first launch
(the account is not asked — each devbox has one; `--account` stays for when the developer names one),
by whichever launching skill gets there first, and hold for every launch after it — a session
that launches nothing asks nothing. `launch.sh defaults` is what names the defaults in that
question, including the account a *new* worktree would inherit, which is not the one the
asking session runs under. See `docs/agents/session-settings.md`.

### Jira parent

`/ticket` takes a Jira id as the first word of its task (`/ticket itm-9909 add the export button`),
lowercased and stripped before the interview. It names the board — `.scratch/<id>/` — in place of the
feature slug, and every ticket carries `**Parent:** <id>`. A second
run on the same id appends to that board. No id, no change. A plan that changes several repos gets
one board per repo under the same name: each ticket (`**Repo:**`) lives on the board of the repo it
changes, cross-repo blockers read `<repo>:<NN>` (exported as `xblockers`; tk-hub resolves them across the client's
boards and launches past one it saw resolved with `--cleared`), and a board refuses to launch another repo's ticket
(ADR 0005 §8). See `docs/agents/jira-parent.md`.

### Contracts and rescope

Tickets carry `**Provides:**` / `**Consumes:**` lines (`<kind> <name>` items, `;`-separated, a consume ending `(from NN)`, `(<repo>:NN)` or `(existing)`) and, for the developer's own work, `**Owner:** me` — never launched, resolved with `--no-code` from `open`. `tk.sh validate <board> [NN]` prints the contract evidence (tk-hub's validator that read it, and its `validate-contracts` brief, were removed 2026-11-25). `/ticket rescope <board> <NN> <why>` runs `tk.sh rescope`, writes a plan diff under `.scratch/<board>/rescope/<id>/` and proposes it with `tk.sh rescope-propose`; nothing changes until `tk.sh rescope-apply` (tk-hub's Apply) — add, change (run state kept, its agent told), split, drop (`**Status:** dropped`). `tk.sh export` carries `rescopes` and each ticket's `transcript`. See `docs/agents/contracts.md`.

### Resume

`tk.sh resume <board> <NN>` starts a new agent where a dead one (an OOM, a restart) stopped: the same worktree as it stands, nothing reset or pulled, `claude --resume` on its newest transcript with a note on what it finds (the full brief when there is none), on the account the worktree's link already names. The launcher's `--resume` path makes only a new workspace. tk-hub calls it through the daemon's `resume_ticket`. An agent still at its prompt without its own `done` (a usage limit, an error) stopped halfway: the board shows it in needs as `agent stopped mid-<phase>` (not human review), and `tk.sh resume` tells it to carry on, or sends the brief a launch stopped at a folder-trust dialog kept; `--note <file>` adds text (a review's requested changes). A launch that fails after making its worktree records the ticket in progress with no agent (the launcher's `WORKTREE_MADE=`), which the board reads as gone, so resume finishes it rather than a relaunch refusing the branch. `tk.sh rebase <board> <NN>` brings a ticket that waited for other work (tk-hub's park "when these merge") onto the base's tip: an unpushed branch only (a PR or pushed branch, exit 13, and a conflict, exit 10, go through the merge flow), the new **Base:** recorded, its agent asked to re-run checks and report (a gone one through `tk.sh resume --rebased`); tk-hub sends it as `rebase_ticket`. See `docs/agents/resume.md`.

### Questions

An agent that needs something only the developer has (a value, which repo, a scope call) writes it to its `{{QUESTIONS_FILE}}` (`[{id, q, blocks}]`) instead of guessing; a blocking one stops it and its card moves to **needs you** as `asks: …`. `tk.sh answer <board> <NN> <answer.json>` writes the answer under the ticket's `## Answers` (so every later launch, resume and rescope reads it), marks the question answered and sends it to a live agent; an answer that reaches the agent as a plain message instead (`tk.sh say`, a card, its own session) is marked by the agent in that file, and `tk.sh digest` / `resume` copy it under `## Answers`; `tk.sh export` carries each ticket's `questions` for tk-hub. Never a secret's value: the agent asks where it lives. See `docs/agents/questions.md`.

### Answers ledger

Every answer (`tk.sh answer`, or one `record_answers` copies from a plain message) is also appended to the repo's `.scratch/answers.md` (gitignored, main checkout), with its ticket and a scope: `"scope": "project"` in the answer file for one that holds for every ticket, else `ticket`. Every launch folds the project-scope entries and its own board's into the brief (`{{ANSWERS_LEDGER}}`, at most `TICKET_ANSWERS_MAX_BYTES`), `tk.sh resume` into its note, and `tk.sh answers <board> [NN|--all]` prints them. The helpers are in `lib/ticket-git-repo.sh`. See `docs/agents/questions.md`, The ledger.

### Project coordinator

`tkc <project> [repo...]` (`skills/implement-tickets/scripts/coordinator.sh`) starts one Claude Code session per project in `~/work/.coordinators/<project>/`, the project's main checkouts added with `--add-dir`, on `TICKET_PCOORD_*`, with `templates/project-coordinator-prompt.md` as its brief. It answers from what it already has, with its own verbs or with one lookup whose target it knows, and opens a thread (`thread.sh`: a session of its own on the project's repos, listed by the hub under the project, reporting back through the inbox as a `thread` event) for every other ask, ticket or not — troubleshooting, code reading, research, a doc, writing tickets (the one thing a thread writes: ticket files under `.scratch/<board>/`). It answers an agent's question when it can cite the source (the ledger, project memory, the spec), brings new ones to the developer, holds go/no-go, scope and secrets for him, launches and resumes inside the policy, writes and rescopes tickets, and merges (a queue too, conflicts through `ticket-merger`) only on his word, script first and gates kept. It can set itself a wake (`wake.sh <folder> add --in 20m|--at 14:30|--every "weekday 08:30" <text>`, kept in the folder's `wakes.json`), which the inbox watcher fires into its inbox as a `wake` event, with no hub call: a pipeline or a deploy to check later, a weekly summary. The developer's instructions for the project (tk-hub's Project settings) reach it as `instructions.md` in its folder, which `coordinator.sh`, `thread.sh` and `loop.sh` put into every brief of the project (`project_instructions_block`); it proposes project-memory lines with `memory.sh` (`memory-proposals.json`), accepted in Project settings, and never edits the memory file. The session is disposable: `handoff` rewrites `state.md`, the next start reads it (`--resume` continues a conversation cut short). For tk-hub's routines UI it keeps three files the daemon carries unchanged: `status.json` (its status line, `status.sh`, rewritten after events and on a heartbeat event the watcher drops only when the project moved), `asks.json` (what waits on the developer as cards — review, decide, task, question, plan — `ask.sh`, whose `answer` verb hands his card answer back as an `answer` event; a manual deploy is a `task` ask, never a per-ticket step) and `loop.json` (the project's loop, read by `loopcfg.sh` into the coordinator's brief, planning threads, `loop.sh`'s rules and each ticket's brief); it asks other coordinators on the box before him with `peer.sh`, and `coordinator.sh --runner --restart` restarts it after a handoff so a loop change keeps its state. tk-hub's daemon hands it events as files in its `inbox/` (a question, a ticket that needs the developer, a ready batch) and tells an idle session in one line; `coordinator.sh --json` prints the folder, first prompt and claude arguments the daemon starts it with (`start_grill` mode `coordinator`). Not the per-ticket coordinator. See `docs/agents/project-coordinator.md`.

### My tickets

A ticket with `**Owner:** me` is the developer's, and it flows through the board's columns like an agent's — blocked, backlog, working, review, human, pr, done, drawn in magenta; **needs you** keeps only what agents and the board ask. Nothing starts it alone: `tk.sh launch --helper` (the board session passes it only for a ticket the developer named; tk-hub never does) opens its worktree and a helper session the developer drives (`templates/ticket-helper-prompt.md`, the ticket's model and effort, no coordinator), which runs the criteria check — and the reviewer where there is a change — when they say it's ready. A change ships as any ticket's; no change is `tk.sh resolve --no-code "<what was done>"`. See `docs/adr/0009-my-tickets-flow-like-agent-tickets.md`.

### Board policy

How a board behaves — `forge`, `require_human_before_pr`, `auto_merge`, `night_shift`,
`autonomy`, `max_parallel`, `usage_gate_pct`, `synthesis`, `base_branch`, `skills`, `mcp` (the MCP servers devboxes' `mcp_servers` put on the box that its coordinator and threads load) — is one JSON object that
tk-hub and the board session both read with `tk.sh policy <board>` (`tk.sh digest` prints it as one `POLICY` line), layered (later wins) from built-in defaults, the
box (`~/.config/tk-daemon/policy.json`), the repo (`.scratch/policy.json`) and the board
(`.scratch/<board>/policy.json`, written by `tk.sh policy-set`). Env `TICKET_FORGE` beats `forge`, and a
policy `forge` acts as `TICKET_FORGE` for every `tk.sh` verb when the env sets none. `base_branch` is
read from the repo layer only, by every launcher, `tk.sh` verb and `sweep.sh`, and `TICKET_BASE_BRANCH`
beats it. See `docs/agents/policy.md`.

### Catalog skills

Skills from the private `skills-catalog` repo, synced by devboxes to `/opt/skills` (off by default, never into `~/.claude/skills`), are turned on per board by the policy key `skills` (a list of names; tk-hub's project Skills tab writes it). `tk.sh launch` passes the board's list as `--skills`; the launcher links each one the catalog holds into `<worktree>/.claude/skills/` (git-excluded) and records them as the ticket's `**Skills:**` line, which `tk.sh export` carries. See `docs/agents/skills.md`.

### Test plan

Every coordinator report ends with a `## Test plan`: 3 to 6 steps on the deployed environment, each with the evidence that proves it; a ticket with `**Tested in:** <batch>` starts it "Tested in <batch>." and lists only what it adds to the batch's test. `tk.sh export` carries `test_plan` and `tested_in` per ticket; tk-hub verifies from the plan and raises no per-ticket Verify for a batched ticket. See `docs/agents/test-plan.md`.

### Batches

`/ticket` names the batches with the developer: tickets one end-to-end test proves together, a harness ticket among them, each a `.scratch/<board>/batches/<name>.md` (what it proves, env, tickets, harness, the test plan skeleton), and each of their tickets carries `**Tested in:** <name>`. `tk.sh batch <board> <NN> <batch|none>` moves a ticket; `tk.sh export` carries `batches`. See `docs/agents/batches.md`.

### Next step

`tk.sh export` gives every ticket a `next`: its one next step, computed from the row the status board draws (`scripts/next-step.jq`), never stored. `owner` is `agent` (build, review, fix, conflict), `hub` (launch, resume, resolve, pr under `night_shift`, merge under `auto_merge`), `daniel` (review, merge, answer, start/work for an `**Owner:** me` ticket) or `none` (blocked, wait, done); `step` is the word, `since` when the ticket last changed, `reason` one line. tk-hub's Day list is the tickets whose step is the developer's, and the hub adds what only it knows (a park, a ready batch's Test, the Deploy he ticks, a refused resolve). See `docs/agents/next-step.md`.

### Short loop (pilot)

A board marked with `.scratch/<board>/loop` (`short`, written by `loop.sh adopt`) is run by the project coordinator alone with `skills/implement-tickets/scripts/loop.sh`: state derived on each call from the ticket file, git, the forge and the box runner (`devbox-run`, devboxes), never stored; one detached session per ticket (`templates/thread-prompt.md`: the session builds and checks the ticket itself on the ticket's model and effort, scouts and researchers when they pay, one final `ticket-reviewer`; no commits; `loop.sh status` shows the box's quota on a `QUOTA` line against `usage_gate_pct`), which writes its stage (`implementing`, `testing`, `reviewing`, `fixing`) to a `stage` file beside its report, so a working ticket reads `working:testing` and only `built` (report saved after the last stage, nothing still running) is finished, as the agent user when the box has it on (the runner's `--agent`); the coordinator opens a draft PR (`loop.sh pr`, no attribution, no model names) and merges only on the developer's word. `tk.sh`'s acting verbs refuse a marked board, and `coordinator.sh` adds `templates/short-loop-section.md` to its brief when a project has one. Its inbox watcher runs `loop.sh watch`, which turns ticket state changes into inbox events, and `coordinator.sh --runner` runs it as the runner session `pc-<project>` (no Herdr, never recycled). tk-slim also runs `coordinator-inbox.sh tick` on every pass, so events are written without a watcher; an event counts as delivered only once moved to `inbox/done/` (announced again after 15 minutes, deleted from `done/` after a day), and each `watch` pass tidies a landed or dropped ticket's session, worktree and branch unless something exists only on the box (`leftovers.json`, raised by the hub) — docs/agents/project-coordinator.md, Delivery; docs/agents/short-loop.md, Tidying. Threads talk to each other through it: each brief lists the board's other open tickets, a thread appends `{to, text}` to its `messages.json` only when their work depends on each other, and `loop.sh watch` delivers it (`tk-relay`, the slim daemon's, so the hub shows it on both threads; `devbox-run say` without it) and shows it to the coordinator as a `message` event. See `docs/agents/short-loop.md` and `docs/adr/0012-the-short-loop.md`.

### Offline boards (the bridge repo)

A box tk-hub can't reach (a client's machine that only calls out) runs its boards on the short loop with its own coordinator and no hub connection, and publishes only their ticket files to a private bridge repo: `loop.sh publish <board>` (copy into the bridge clone named in `<repo>/.scratch/bridge`, commit, push), run by the inbox watcher on every pass. Such a board commits `.scratch/<board>/offline`, naming its box (`hostname -s`, or `TICKET_BOX`). On every other box (a clone of the bridge repo, pulled on a timer by devboxes' `bridges`) the board is read only: `loop.sh status`/`watch` take each state from the ticket file alone (resolved, dropped, `Blocked by`, in-progress; `ready` is what that box starts next), every other verb refuses, and `coordinator.sh` adds `templates/offline-section.md` (tell what is done, next and blocked; start nothing); the running box's brief gets `templates/bridge-section.md`. Ticket text of an offline board carries no client names, ids or output; the bridge repo's pre-commit hook refuses what it recognises. See `docs/agents/bridge.md` and `docs/adr/0013-offline-boards-over-a-bridge-repo.md`.

### OpenSpec (proposed)

Not built. For a repo that does spec-driven development with OpenSpec, the plan is a third ticket kind, `**Kind:** spec`, turned on by the repo policy key `spec: openspec`: `/ticket` writes one OpenSpec change per ticket, the board builds it with our usual brief (tasks ticked, one criteria checker per scenario), a `spec` gate runs `openspec validate --strict`, and the ticket's branch archives the change before the PR. tk-hub needs no change. See `docs/adr/0010-openspec-spec-tickets.md`, which ends with the build order.
