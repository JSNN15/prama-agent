# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [7.4.0] - 2026-12-14

### Added
- **An external audit log (`PRAMA_AUDIT_SINK`)**, off by default, for environments where every
  intervention must be logged: agents started and stopped, merges (mode, branch, base, commit, tested or
  pull request) and notices created, acknowledged and closed, one JSON line each. `file:/path` appends to
  a file (flock), and `https://…` POSTs each line. The URL never reaches a command line.
  - An event that cannot be delivered waits in a private spool and goes first next time, in order.
  - An administrator can fix it in the host policy, where it holds over users' files.
  - `audit` reports where events go, warns while some wait or the sink is not valid, and lists a webhook
    under `network`.

## [7.3.0] - 2026-12-14

### Added
- **The map next to an inventory you already have.** `eco check --against <file>` compares the map with
  an organisation's service manifest or server list (JSON, or YAML through PyYAML or `yq`): entries one
  has and the other lacks, and host, path or tier that disagree. It writes nothing. `eco import <file>
  [--dry-run]` starts the map from it: one `apps/` or `hosts/` file for each entry the map lacks, never
  touching one that exists, skipping ids that are not safe file names, every value on one line.

## [7.2.0] - 2026-12-14

### Added
- **Zones a container serves from.** `survey` lists the bind mounts of running containers (docker,
  podman: only where each comes from and where it goes, never the container's environment). `audit`
  crosses zones and their worktrees with them and warns ("zone X is mounted in container Y: a merge there
  is a deploy"; information on a context-only host). `zones add` warns when the folder is mounted.
  `eco check --survey` warns about a production application whose folder a container mounts and whose map
  entry has no `deploy:`.

## [7.1.0] - 2026-12-13

Feedback from adopting v7.0.0 on a production host: secrets stay out of agents' branches, a host can be
context only, and production applications without CI get the deploy path they really have.

### Added
- **Context only (`PRAMA_LAUNCH=0`)**: the plugin, the inbox, the map and the notices, without teams.
  prama refuses to launch an agent or a team (command line, `--direct`, menu, swarm, fleet). An
  administrator can set it in the host policy (`/etc/prama-agent/config.env`), where it holds over users'
  files. `setup --profile context` writes it as one block of `config.env`, with no yolo, no zone
  discovery, no worktree copies, no watchdog and no Telegram; the work and context profiles replace each
  other.
- **`verify:` in `apps/<id>.md`**: how a deploy is checked. It reaches the session's context and
  `eco show`.

### Changed
- **No files are copied into worktrees by default.** `PRAMA_WORKTREE_COPY_FILES` was
  `.env .env.local .mcp.json`, copied into every agent's worktree and into the merge-test tree.
  **Migration:** if your executors need them, set `PRAMA_WORKTREE_COPY_FILES=".env"` (or the list you
  had) in `config.env`.
- **The production tier follows the application's `deploy:`.** When an application says how it deploys,
  its sessions are told that path and its `verify:` step, instead of a pull request with green CI they may
  not have. With `deploy` and no `verify`, they are told to ask how a deploy is checked. `eco check` warns
  about a production `deploy` without `verify`, and notes production applications with no `deploy`.
- **`audit`**:
  - a new `launch` row says whether prama launches agents here or the host is context only;
  - on a context-only host, privileged groups and yolo are information, not warnings: the same risk as
    any Claude Code session of that user (still reported). Running as root stays a warning;
  - worktree files are a warning when they hold secrets (`.env*`, `.mcp.json`, keys, `*secret*`…), and ok
    when none are copied;
  - `isolatePeerMachines` off is a warning on a host the map calls production (its `hosts/<id>.md`, or an
    application there with `tier: production`), in line with item 7 of SECURITY-REVIEW's checklist.
- **Releases are cut by the merge.** A merge to `main` that changes `VERSION` tags that commit and
  publishes the release (tarball, `SHA256SUMS`, build provenance) in the same run; no one pushes the tag.

## [7.0.0] - 2026-12-13

prama becomes the layer across your Claude Code sessions, projects and hosts, built on what Claude Code
already does: plugins, hooks, Remote Control and messages between sessions
([ADR-0007](docs/adr/0007-claude-code-is-the-platform.md)). Teams, the plan, the watchdog, the TUI and agy
support are unchanged.

### Added
- **A Claude Code plugin (`prama`)**, shipped in the repository (`plugins/prama`, marketplace in
  `.claude-plugin/`) and installed from your checkout with `prama-agent plugin install`, without network.
  - **Hooks.** In every Claude Code session of your user, including those prama did not start, they
    record the session's state and give it its place in the ecosystem map as context. They also title
    it `<app>@<host>`, unless you named it, and your first prompt completes the title. They do nothing
    when `prama-agent` is missing. After a tool call, the wrapper checks the session in bash alone and
    starts prama only when the session was waiting.
  - **Skills.** `prama-onboard` sets up a host and reports what is missing. `prama-survey` reads the
    host and reconciles it with the map. `prama-ecosystem` plans with tier, contracts, consumers and
    verification. `prama-notify` announces a change and handles notices addressed to you. There is also
    a `/prama:inbox` command.
- **`prama-agent inbox`.** Every session, most urgent first:
  - needs you: a question, a permission or an input;
  - blocked, with its reason;
  - finished and unanswered;
  - waiting on CI (`gh pr checks` / `gh run watch`, foreground or background);
  - background work;
  - working, idle, or gone (its process died).

  Each row has its last line and its Remote Control link. `--host` / `PRAMA_HOSTS` read other hosts
  over your own SSH (one read-only command, which a forced-command key can enforce). `--watch` and
  `--json` are available.
- **The ecosystem map (`prama-agent eco`)**: one git repository, which can live inside an existing
  documentation project, with an `apps/`, `hosts/` or `notices/` Markdown file for each application,
  host or notice.
  - `eco show`, `eco where`, `eco consumers`, `eco context`, `eco sync`.
  - `eco check` checks consistency, and drift against a survey.
  - A folder maps to its application by its path on its host, and a clone elsewhere by its git remote.
- **Change notices (`prama-agent notice new|list|show|ack|close`).** The consumers come from the map.
  Each affected application's sessions see an open notice at start until it acknowledges it.
- **`prama-agent survey`**, a read-only host inventory:
  - repositories, services, timers, cron, containers, ports, web sites, tools;
  - the user's privileges.

  It never opens `.env` files, and it redacts credentials in cron lines and remote URLs.
- **`prama-agent audit [--json] [--strict]`**, the installation's security posture.
  [SECURITY-REVIEW.md](docs/SECURITY-REVIEW.md) is written for whoever approves prama at work.
- **Verifiable releases.** Each release carries a tarball, `SHA256SUMS` and GitHub build provenance.
  [AGENT-INSTALL](docs/AGENT-INSTALL.md) has an agent verify them, install for the user only, install
  the plugin and onboard the host.
- **`setup --profile work --remote`** keeps Remote Control on for the sessions prama starts.

### Changed
- prama starts Claude Code's Remote Control sessions as `<session>@<host>`, so the claude.ai and phone
  lists tell hosts apart.
- `_config_set` accepts `PRAMA_ECOSYSTEM`, a folder, and `PRAMA_HOSTS`, SSH aliases.

### Security
- Four new invariants (ARCHITECTURE 26–29):
  - the map reaches a session's context only as capped, control-character-free data;
  - other hosts are read, never driven, and agents get their rows without free text;
  - plugin hooks never disturb a session;
  - the survey reads, counts and redacts.
- Agent-to-agent messaging over SSH, planned for v6.19, was dropped. It would have given agents keys to
  other hosts. Claude Code's own cross-session messaging, gated by `isolatePeerMachines`, is used instead.

## [6.18.0] - 2026-12-13

### Added
- **A work profile, installed by an agent.** `prama-agent setup --profile work [--zone <name>=<path>]…`
  configures a work machine without questions: only Claude, no yolo, no Remote Control, merges as pull requests,
  no zone discovery (the zones you name are added; ones you already had stay), no `.env` copied into
  worktrees, no Telegram, at most 4 agents (one block of the user's `config.env`, replaced when applied again). [docs/AGENT-INSTALL.md](docs/AGENT-INSTALL.md) is written for a
  Claude Code session to install a pinned release for the user, apply the profile, check it and hand over.

### Changed
- **The coordinator splits work by context, not by role** (Anthropic's guidance on multi-agent systems: every
  handoff loses context, role splits spend more on coordination than on work). An executor gets a whole piece:
  the change, its tests and its docs; small or tightly coupled work is done by the coordinator or given whole to
  one executor; work across zones has one owner or a contract fixed first; a verifier needs explicit criteria,
  and fix-and-verify rounds are capped. It no longer says to leave all implementation to executors.
- **A merge waits for the worker's mail.** `worktree merge` refuses while the worker has messages it has not
  received yet (a correction would land after its work did); `--unread-ok` merges anyway.

### Security
- An agent can no longer pass the CLI it launches `--mcp-config`, `--plugin-dir`, `--plugin-url`, `--add-dir`,
  `--agents`, `--agent`, `--permission-prompt-tool` (they run or reach things without a prompt),
  `--setting-sources` (fewer sources drop the project's deny rules) or `--bare` (no hooks: prama could not
  see it), nor launch with, or `fleet edit` another agent to, a preset that
  pre-approves tools or brings those in, unless it runs in yolo itself.
- Configuration files run only when owned by the user or root and not writable by others (by their group only
  when it is the user's own, as umask 002 leaves them; links are followed). prama writes its own config private.
  If `stat` answers in a form prama does not know, the file is ignored rather than misread.
- The host's `/etc/prama-agent/config.env` has the last word on `PRAMA_ALLOW_YOLO=0` and `PRAMA_PROFILES`:
  those lines are read from the file as data after every config ran, so a user's `config.env` cannot undo
  them by changing variables. A host file that is ignored (not root's, writable beyond root's group, or
  unreadable), or a policy line that is not plain (`KEY=0;`, `declare -x …`), applies that policy at its strictest
  (no yolo, only the default provider) instead of none. A user's `config.env` is still bash: see HARDENING.md
  for what does hold.
- `setup --profile work` refuses a profile block that lost its end line instead of duplicating it.
- A process detached from an agent's pane (`setsid`, a double fork) is still that agent: its `TMUX_PANE` names
  it when its parents no longer do (only a pane of prama's own server counts, and never for the server's own
  jobs: key bindings and menus stay the operator's, and the server no longer keeps a `TMUX_PANE` it inherited).
- The bus log replaces keys and tokens with `***` (API keys, bearer tokens, GitHub, AWS, Slack and Telegram
  tokens, the values of loaded secrets) and rotates past `PRAMA_EVENTS_MAX_KB` (20 MB) without losing a
  line to writers in flight.
- `prama-agent update` on an installation pinned to a release says which one to name, instead of failing.

### Fixed
- `setup --profile work` shows next steps for the zones it was given, not for a folder found before
  discovery was turned off; `doctor` reports Telegram screens as off when Telegram is.
- The installer speaks the user's language (`PRAMA_LANG` or `LANG`; English otherwise): it was Spanish only.

## [6.17.0] - 2026-12-12

### Fixed
- **A finished task no longer reads "changed after it was checked" forever.** When a task was checked on the
  base after its branch had been merged, the branch an agent left behind was older than what was checked, and
  prama took that as a change. Every task of a closed agent stayed flagged, and the coordinator was told so
  every hour: in real use, more than 400 warnings in two days, and hundreds of coordinator turns re-accepting
  the same tasks, overnight included. A branch behind a check that is already in the base is not a change (one
  rewound behind a check that never landed still is).
- **"run /login to restore Remote Control" is not a block.** Claude Code shows it when only the phone link is
  lost; the agent keeps working. It was reported blocked (login) for days, re-blocked minutes after each recovery.
- **Listing the fleet no longer reads the whole process table once per agent.** Each agent's lookup ran in a
  subshell, which cannot keep its parent's cache, so every row paid a full `ps` of the host. Measured on an
  isolated server with 8 agents: `status` 4.1 → 1.1 s, `sessions --json` 4.8 → 0.6 s, `bus status` 3.5 → 1.6 s.

### Changed
- **The watchdog says less, and once.** Each message typed into a coordinator costs it a turn over its whole
  context.
  - A block or a stop is told after `PRAMA_ALERT_GRACE` seconds (90): blips that clear by themselves, and their
    "recovered", are never told. An agent that keeps falling back counts from the first time, and the same
    problem is not told again for `PRAMA_ALERT_REPEAT` (30 min).
  - A busy agent gets the watchdog's notes in one digest when it is back at its prompt, each note once.
  - Plan notes: one message per pass, repeated only when the task changed or after `PRAMA_PLAN_REPEAT` (6 h),
    and logged in the bus as `plan` events (they were invisible).
  - Quota: one warning per account and window, kept on disk across dips and watchdog restarts.
- **The agent list, `status`, `bus status` and `fleet status` read the states the watchdog publishes** each
  pass, instead of every screen. Delivery never trusts that copy.

### Added
- **Shortcuts you can find from inside an agent.** `Ctrl+b Space` (and a right click) opens a menu with every
  action and its key, no Alt needed; `Ctrl+b ?` and a `?` button show the shortcuts; every bar button shows its
  key. `Alt+1…9` go straight to an agent (`PRAMA_JUMP_KEYS=0` leaves them to the agent). The right click no
  longer opens tmux's own menu, whose Kill and Respawn lose the agent's conversation.
- **`attach`, `logs` and `capture` take an agent's number or a unique part of its name**, for the operator.
  `stop`, `send` and agents still need the exact name.
- **After a reboot, the menu offers `↺ Restore` first**, one Enter for everything that ended by itself.
- **prama inside your own tmux keeps its bar.** Cockpit viewers are told apart by their terminal, not by
  `TERM`, which also matched any outer tmux.
- The examples use agy's Gemini 4 model ids.

## [6.16.1] - 2026-11-08

### Fixed
- **An agent no longer outlives its pane.** When the tmux server went away (a crash, `tmux kill-server`) or a
  session was closed from tmux itself, only each pane's supervisor got `SIGHUP`, and bash runs a trap only once
  the foreground command ends: the supervisor sat waiting for its agent, and the agent, which only read EOF,
  kept running where nobody could see or stop it (agy ignores `SIGHUP`). The supervisor now waits with `wait`
  and ends the agent at once (TERM to the pane's group, KILL after 5 s). Ctrl+C belongs to the agent while it
  runs: an agent that quits on it leaves the supervisor's menu and the scrollback, instead of closing the pane.
- **A reader stopped at Claude Code's plan approval, and prama typed over it.** "Would you like to proceed?" was
  not recognised as a dialog, so the reader read as READY: queued tasks were typed into it, and coordinators
  answered it with `send "1"`, which approves the plan and turns auto mode on, in the zone's checkout. The plan
  approval is now a dialog (WAITING: nothing is typed, no agent can answer it, the operator is told after 2
  minutes), and a Claude reader is launched without `ExitPlanMode`, so it cannot ask to leave plan mode. Its
  role prompt says the deliverable is a bus report, and the coordinator's that a reader cannot write files.

## [6.16.0] - 2026-11-06

### Changed
- **An idle fleet costs almost nothing.** The watchdog asks tmux once per pass and only looks at a session when
  something it can be judged by changed: output on its screen, a write to its state, hooks or quota, work queued.
  Everyone is looked at every `PRAMA_WATCH_FULL` passes (60, about 5 minutes). Measured on an isolated server with
  mock agents, % of one core: 8 idle agents 44 → about 1, 32 idle agents 84 → about 1, 8 working agents 34 → about 16.
- **Modules most commands never use are read when first needed** (the menu, Telegram, setup, preferences, feedback,
  memory, fleet): the watchdog holds 10 MB instead of 14, and every fork it makes is cheaper. State paths are built
  without subshells, and an idle agent's status line no longer rewrites its quota file.
- **Telegram is optional, and can be turned off.** Until it is set up nothing of it is loaded or shown. `prama-agent
  telegram off` (`PRAMA_TELEGRAM=0`) stops the bot and keeps its configuration for `telegram on`. Setup and the docs
  now point to Remote Control first.

### Fixed
- `TG_SYSTEM_CONF` was fixed to `/etc/prama-agent`, ignoring `PRAMA_SYSTEM_CONFIG_DIR`: a test run could reach the
  real Telegram bot.
- The README's comparison left out Agent Deck and NTM, and said Gas Town has nothing for quota (it has `gt quota`).
- Docs: sizes, the `jq` requirement (the installer requires it) and shipped items still listed as next.

## [6.15.0] - 2026-11-06

### Added
- **`plan accept <id> "<what was read>"`**, for work no command can prove: a document, an analysis, a decision.
  It records who read it and on which commit. A task's owner cannot accept its own work; the operator's word is
  recorded as theirs.
- **`--check "<command>"`**, what `plan verify` runs. It is never cut short: one over 1000 characters is refused.
- **The merge gate records itself.** `worktree merge --test` puts its result on the open tasks of that branch's
  owner, with the commit it tested; a failure reopens a task called done.

### Changed
- **`--accept` is words, and is never executed.** A task that only has `--accept` now needs a `--check`
  (`plan set T3 check="<command>"`) for `plan verify` to run it. This was a command that real plans filled with
  prose: `plan verify` ran it through a shell, cut to 200 characters (`rm -rf build/tmp/generated` became
  `rm -rf build/tm`).
- The text of a `bus report --task` is history, not evidence: it used to stop a task showing as unverified.
- The coordinator's prompt says how to close a task each way; it never mentioned `plan verify`.

### Fixed
- **`✓ checked` stayed after the work changed.** It survived reopening the task, a later commit that broke the check
  and a change of the check itself. Reopening or changing the title, files, `--accept` or `--check` now clears it, and a
  commit afterwards on the owner's branch (or, with no branch of its own, to the task's declared files) shows it
  as `↻ changed after that`.
- `PRAMA_WORKTREE_LINK` made every check count as uncommitted work.
- `PRAMA_VERIFY_TIMEOUT` could be overrun by anything a check left in the background.

## [6.14.0] - 2026-11-06

### Fixed
- **`main` could hold code that had not passed, and merges could undo each other.** `worktree merge --test`
  merged into the base, tested in the zone's folder and undid on failure: `main` and a folder that services
  may mount held untested code meanwhile; two merges at once could report success with neither branch in
  `main`, and an edit made during the tests was lost. The merge is now made and tried in the repository's
  integration worktree (`.prama-worktrees/<repo>/.integration`), merges into a repository run one at a time,
  and the base moves by fast-forward only after the tests pass. **Tests now run from another folder**: whatever
  depends on the folder's name has to be set (for `docker compose`, `name:` in the file).
- `PRAMA_MERGE_TEST_TIMEOUT` could be overrun by anything the tests left in the background; it is now also ended.
- The `merged` event says whether the merge was tested.
- **`restore` could hand a conversation to the wrong agent.** With no tmux server running, the conversation id
  reached the server's environment, and every agent launched afterwards resumed that conversation.
- **`worktree sync` threw away a resolution.** Run again before committing a resolved conflict, it aborted the
  merge. It now refuses, and `worktree merge` refuses over an open merge too.
- **A usage limit drained the queue into an agent with no quota.** The block expired after `PRAMA_BLOCK_TTL`
  whatever the reset time said, so a queued task was typed every 15 minutes and failed, and nothing woke the
  agent at the reset. A limit with a known reset now holds until then, and the agent is told to carry on,
  ahead of its queue.
- **`send` to a stopped agent ran the text as a shell command.** It now refuses (`--force` for the operator).
- **One failed call to tmux wiped the state of live agents**, reported as `vanished`. Only tmux answering that
  a session does not exist counts now.
- **The watchdog died silently.** A non-numeric value in a quota file ended it, and nothing brought it back
  until the next launch. Those values are ignored; it restarts itself if it crashes, and comes back when an agent
  ends a turn unless the operator stopped it.
- `bus report --help` was delivered as a report.
- The scratch recipe in `CLAUDE.md` still loaded the real zones from `/etc/prama-agent`.

## [6.13.0] - 2026-11-06

### Added
- **What needs you, in the status bar.** `▲ 2 <first>` (`▲2` on a phone) counts the agents that cannot move
  without the operator: a dialog, a block a person has to clear, a stopped agent no running coordinator
  handles (an assistant always counts). A usage limit counts only when no running coordinator can act on it,
  because otherwise it clears by itself and the coordinator is told.
- **`Alt+o` (`PRAMA_ASSIST_KEY`) now goes to what needs you**, the most urgent first and the next one on each
  press, then the assistant that called; with nothing pending, the newest assistant, as before. Tapping `▲`
  does the same. Inside a cockpit it moves the focus and keeps the team view.
- **A ring on the operator's terminals** when something starts needing them: a bell and an OSC 9 notification,
  except on a terminal already on that agent. At most one every `PRAMA_TERMINAL_NOTIFY_GAP` seconds (30);
  `PRAMA_TERMINAL_NOTIFY=0` turns it off. A terminal that stopped reading costs the watchdog 2 seconds and
  cannot hang it. An assistant calling rings too.

### Fixed
- `★` showed the first 14 characters of the name, so an auto-named assistant read `prama-backend-`: it now
  drops the prefix, like the status bar's session name.

## [6.12.0] - 2026-11-04

### Security
- **A bus message could approve a permission dialog.** Reproduced with real Claude Code: prama read the
  dialog as "working" (it shows `Esc to cancel`), pasted the message and pressed Enter, and Enter on that
  dialog means *Yes*: the command ran and the message was lost. A session showing a dialog is now `WAITING`:
  nothing is typed into it, queued messages wait, an agent can never answer it, and `prama-agent send` (also
  Telegram's Talk) refuses unless the operator adds `--force`. If it stays open `PRAMA_WAIT_ALERT` seconds
  (120) the operator is told once.
- **`--ask` did not ask.** With no flag Claude Code takes the account's default mode, which can be auto mode:
  prama showed "confirm each action" while nothing was confirmed. `ask` now passes
  `--permission-mode default`. Agents launched with `--ask` will start prompting.
- A server started from inside a Claude Code session passed that session's identity to every pane, tokens
  included; `claude` then refused to start. The generated tmux.conf unsets them.

### Added
- **`bus assign --wait [seconds]`**: returns once the CLI's own hook saw the prompt submitted; exit code 3
  when it was only typed or queued. Plain `assign` now says it *typed* the task, not that it was delivered.

### Fixed
- "Working" was read from the words anywhere on the screen: an agent writing "Working directory…" looked busy
  and its queue stalled, while agy's real footer (`esc to cancel`, lowercase) and Braille spinner were missed.
  It now follows each CLI's own footer and spinner line, with rules from Herdr's manifests (Apache-2.0) and
  tests on real captured screens. agy's rules were not checked against a live agy (its quota was exhausted).
- Two messages sent to one session at the same time could merge: sending now takes a lock per session.

## [6.11.0] - 2026-11-03

### Added
- **`prama-agent restore [<session>|--all|--json]`** (also `fleet restore`): a session that ended comes
  back with the same spec, folder and conversation; its queued tasks are still there and a member
  rejoins its team (`--all` restores coordinators first). It refuses a conversation another process
  still uses, a folder that changed, and daemons (their task is not saved). An agent can bring back
  only an agent it launched, never a coordinator.
- **The watchdog tells when a session ends and nobody closed it through prama**, once, to its
  coordinator, the operator's terminals and Telegram, with the command to bring it back, and it is
  logged as a `vanished` event. Closing on purpose raises no alert; closing from the session's own menu
  is now logged too. `prama-agent status` lists what ended, for a server that rebooted. The newest
  `PRAMA_CLOSED_KEEP` (30) sessions stay saved.

### Fixed
- The watchdog logged `bad array subscript` when a session ended while it was being checked.

### Changed
- README: Herdr in the comparison table.

## [6.10.1] - 2026-11-03

### Removed
- `prama-agent demo` (added in 6.10.0) and `lib/demo.sh`: code the project does not need. The README
  demo and its generator (`make demo`, `tools/demo.sh`) are a different thing and stay.

## [6.10.0] - 2026-11-03

### Added
- **`prama-agent demo`**: try prama in a minute with no account and no tokens. A sandbox with its own
  tmux server, state, HOME and git repository runs simulated agents through the real prama commands:
  the coordinator plans and delegates, the executors commit on their own branches and report, the
  merges run the tests, the plan closes with evidence and an assistant waits for you. Nothing real is
  touched (the host's config, `~/.claude`, `~/.gemini`, the live fleet); `demo stop` deletes it.
- **Agent types of a team**: the coordinator saves the kinds of agents its work needs (a code
  executor, a guide to the project's CLI, a marketing assistant…) with
  `fleet type add <name> --role assistant|executor|reader --agent A [--model M] [--plan] --brief "…"`
  and launches them with `fleet spawn --type <name> [--brief "…"]`; the operator sees them with
  `fleet type list`. Types are data in the team's private state and hold no tools, MCP servers or
  skills, and nothing above ask.

## [6.9.0] - 2026-11-03

### Added
- **Assistants: agents that work for the operator.** A new role, `assistant`: the coordinator (or the
  operator) launches one with a brief, `fleet spawn <agent> <zone> --role assistant --brief "…"`, and
  the operator talks to it directly while the team goes on building (a guide to the codebase, help
  with the project's CLI or services, marketing copy, research). The brief is its system prompt (agy:
  its first message), kept beside its state so restarts keep it; it stays within the brief and sends
  what needs the team (a code change, a bug, a decision) to its coordinator with `bus report`.
  Coordinators are told when and how to launch one.
- **The operator is told, the screen is not moved**: `★ <name>` in the status bar (tap it, or
  `Alt+o`, `PRAMA_ASSIST_KEY`), a message on every terminal attached to prama, and a Telegram
  notification with **💬 Talk**. The agent list shows assistants first. `PRAMA_ASSIST_OPEN=switch`
  takes an operator who has been idle for `PRAMA_ASSIST_IDLE` seconds (60) straight to it.
- **Nobody types over the operator**: while they type in an agent (attached or from the cockpit), bus
  messages to it wait in its queue, `PRAMA_HUMAN_HOLD` seconds (20) after the last key, or
  `PRAMA_ASSIST_HOLD` (180) for an assistant; the watchdog delivers them afterwards.
- What the operator types into an assistant is private: other agents cannot read its screen with
  `logs`/`capture` (`PRAMA_ASSIST_PRIVATE=0` allows it). A plan task an assistant holds is never
  flagged stale.

### Changed
- README: the coordinator choosing its executors and launching assistants; the comparison table is
  dated by month and lists OpenCode (experimental).

## [6.8.1] - 2026-11-03

A review of v6.8.0 found these, each reproduced on an isolated tmux server; every fix has a
regression test.

### Fixed
- **`Alt+a` did nothing on Enter**: `display-popup` does not expand `#{client_name}`, so the picker
  switched a client that does not exist. The key now goes through `run-shell`, like the `☰` button.
- **The cockpit was rebuilt on every use** (`Alt+c`, the picker's cockpit row, the menu), kicking
  whoever was watching: its layout signature was stored with a session target that tmux 3.4 refuses.
  When the team changes, the new layout is built beside the old one and its viewers are moved over.
- **Per-launch variables leaked into the tmux server**: a server started by `swarm` kept
  `PRAMA_TEAM`, `PRAMA_TEAM_ISOLATE` and `PRAMA_TEAM_BASE` in its global environment, so later agents of
  other teams were recorded in the wrong team and told they were isolated. The generated tmux.conf
  unsets them, and an agent a coordinator launches takes its team from that coordinator.
- **agy never got its role prompt** (bus, team, branch, plan): it has no system-prompt flag. A new agy
  conversation now gets it as its first message (`--prompt-interactive`).
- **`prama-agent restart` and Telegram's restart button** reran the pane's original command: changes
  made with `fleet edit` were lost, Claude refused the reused `--session-id`, and the killed runner
  wiped the session's state. They now restart in place from the saved spec, like `fleet restart`.
- A team executor restarted in place (`fleet model`, `fleet edit`) lost its role prompt.
- A Claude agent restarted before its first message tried to resume a conversation that did not exist.
- **The watchdog could type a queued task into a plain shell** (an agent dropped to `[s] shell`), which
  ran it as a command; it now reads the pane's command like every other sender.
- Control characters in a message were typed as keys (ESC ended the paste, `ESC [ Z` is Shift+Tab,
  Claude's permission mode). Only text is typed.
- `capture`/`logs N` and state detection read N lines **plus the whole screen**: stale text kept agents
  WORKING or STANDBY, and a block reported by hooks lost to a "Working…" line still on screen.
- An expired limit block never cleared while its error text was still on screen (the queue stalled).
- **Guard rails** were skipped by the top-level commands: an agent could `stop --all`, stop, restart or
  type into a coordinator, or launch a coordinator directly. They now follow `fleet`'s rules.
- **Teams leaked into each other** (invariant 14): a coordinator's report went to another team's
  coordinator, alerts about a coordinator reached every coordinator of the zone, and `bus assign <role>`
  fell back to other teams.
- `worktree merge --test` could leave the merge in the base when the tests wrote to a merged file,
  while saying it was undone. It now resets to the exact commit from before and checks it.
- Queued messages lost their sender, and one starting with `[` was delivered as is (it could pose as
  `[TASK FROM operator]`). Queued text now carries its real sender; a failed delivery keeps its turn.
- `worktree status/merge/clean` ignored workers closed with `fleet kill`, and `worktree clean` never
  removed anything. Cleaning now checks the worktree's own commits too (a renamed or deleted branch, a
  detached HEAD) and reports a worktree git could not remove.
- An agent could write another team's memory (invariant 17); `bus assign --task` to an agent outside
  any team exited 1 silently; `plan verify` checked the base checkout when the owner of a task in an
  isolated team was gone.
- A coordinator of an isolated team that added an executor with `fleet spawn` got one editing the base
  checkout: it now gets its own worktree.
- The permission ceiling missed agy's `--mode` and opencode's `--auto` in pass-through arguments; a
  launch could reuse the pass-through flags of a dead session with the same name; agents could take
  names reserved for prama's own sessions; branches whose names slugify alike shared a worktree folder;
  a linked `node_modules` counted as uncommitted work.
- A session without a zone emptied every listing; `--internal-hook` exited 1 when prama could not
  start; `cockpit --team` without a value looped forever; the cockpit of an agent outside any team
  mixed every team of the zone; the watchdog could press Enter on a paste of the operator's;
  `worktree merge --pr` reused a closed pull request; `git log` read a branch named like a file as a
  path; a daemon reconfigured in place kept its old permissions and provider.
- tmux.conf is regenerated when the navigation keys, the compact width or prama's path change.

### Added
- `CLAUDE.md`: how to work on prama-agent (commands, the live-checkout warning, conventions and the
  tmux pitfalls behind these fixes).

## [6.8.0] - 2026-11-02

### Added
- **The coordinator picks its executors**: `swarm --workers auto` creates a team with its coordinator
  alone, told to plan and launch the cheapest agent and model that fits each task; `--workers ask`
  makes it propose the team (agent, model, how many, why, which quota) and wait for the operator's OK.
  The new-team menu offers both before the list of agents.
- **`fleet agents [--json]`**: the agents that can be launched, each account's quota (5h and 7d windows,
  resets), whether a 429 blocked it recently and a cost hint per agent. Quota is now kept per account
  (agent + profile), so it outlives the sessions that reported it. Coordinators are told to check it
  before launching anyone and to ask the operator when the choice is costly or nothing fits.

### Fixed
- A message typed into an agent that was still starting up (the team brief, typically) could stay in
  Claude Code's prompt as `[Pasted text #1 +1 lines]` until someone pressed Enter: the Enter arrived
  inside the paste. Messages are now pasted as one bracketed paste with a short pause before Enter
  (`PRAMA_SEND_DELAY`, 0.3 s), and the watchdog submits a message prama typed that is still sitting in
  the prompt, once, within two minutes (never a paste of the operator's).

## [6.7.0] - 2026-11-01

### Added
- **`plan verify <task>`** (and `plan done <task> --verify`): prama runs the task's acceptance check
  (its `--accept` command) where the work is, the owner's worktree in an isolated team, and records the
  exit code and the commit. A pass is evidence prama saw itself (**✓ checked by prama** on the board,
  the menu, Telegram and the HTML export); a failure (**✖**) reopens a task that was marked done, is
  kept in the plan's history and reaches Telegram. At a terminal the operator confirms the command
  first (`--yes` skips). `PRAMA_VERIFY_TIMEOUT` (1800 s) bounds it.
- Plan alerts (stale, unverified, overlap, owner gone, ready) now reach Telegram too, with the team's
  buttons, not only the coordinator.
- README demo: a 35-second GIF in each language, rebuilt by `make demo` from the same demo fleet as
  the screenshots; every screen is real prama output.
- `docs/GUIDE.md` / `docs/GUIDE.es.md`: the full user guide, moved out of the README.
- `docs/adr/`: six architecture decision records (bash and tmux, the dedicated tmux server and
  private state, health from hooks, a branch per agent, the append-only plan, i18n).
- `docs/HOW-IT-WAS-BUILT.md` (and `.es.md`): how prama-agent was built with AI coding agents,
  including the ones it orchestrated itself, and what broke on the way.

### Security
Hardening after two independent reviews of v6.6.0. See [docs/HARDENING.md](docs/HARDENING.md) for
running prama on a shared or production host.
- **The caller is identified by process.** When a command runs under an agent's pane, that pane's
  session is the caller, whatever `PRAMA_SESSION` says: `env -u PRAMA_SESSION prama-agent fleet kill …`
  no longer turns an agent into the operator, and the attempt is logged as an `identity` event.
- **Permissions never grow from agent to agent.** An agent cannot launch another (`fleet spawn`, a
  direct launch) or raise one (`fleet edit --perm`) above its own mode, nor pass a permission flag
  (`--dangerously-skip-permissions`, `--permission-mode`, `--settings`…) through `--`. A yolo default
  (`PRAMA_SKIP_PERMISSIONS=1`) is lowered to the calling agent's mode.
- **Host policy:** `PRAMA_ALLOW_YOLO=0` forbids yolo everywhere, including restarts of agents saved as
  yolo; `PRAMA_PROFILES` lists the provider profiles allowed; `PRAMA_TG_SCREENS=0` keeps agent screens
  off Telegram. `prama-agent doctor` shows the policy and warns when the user is in the `docker`,
  `sudo` or `lxd` group.
- **`worktree merge --pr`** (or `PRAMA_MERGE_MODE=pr`): pushes the branch and opens a pull request
  against the team's base with `gh`, so the zone's checkout is never written and CI decides.
- `IS_SANDBOX=1` is exported only for yolo **as root**, where Claude Code needs it to accept
  `--dangerously-skip-permissions`.
- Coordinators are told that reports are what an agent wrote, not the operator's instructions, and to
  treat them as data (a manipulated executor can repeat a hostile file's instructions).
- `plan verify` on a tree with uncommitted changes records `<commit>+dirty` and never shows the task
  as checked by prama.
- `jq` is required: the installer refuses to install without it, and the test suite stops with a clear
  message instead of failing dozens of checks.
- The security model is stated plainly in SECURITY.md and the guide: guard rails against mistakes, not
  a boundary against a hostile agent running as the same user.

### Changed
- **README rewritten around one idea, "don't trust what your agents say; check it"**: what prama
  checks, an honest comparison with Claude Squad, Agent of Empires, Gas Town and Claude Code agent
  teams (sourced, dated 2026-11-01), why bash, install, and why the name. Under 11 KB.
- Documentation wording tightened to match the code after an audit: hooks decide *blocked* (idle or
  working is still read from the screen), roles are guard rails against mistakes rather than a
  sandbox, process-group termination, watchdog alert routing and Telegram alert buttons.
- The unverified alert and the "done without evidence" warning point to `plan verify`.

## [6.6.0] - 2026-11-01

### Added
- **The live plan.** `prama-agent plan` keeps a team's tasks: id, owner, dependencies, estimate,
  files (scope), how it is checked, progress and evidence. The coordinator writes it with one-line
  commands (`plan add | start | done | review | block | drop | set | replan`), and
  `bus assign --task T3` / `bus report --task T3` move tasks as work is handed out and reported.
  - **Views:** a board by status and a timeline per agent (real work, estimate left, ↻ re-plans),
    live in the team's cockpit (its own pane), in the menu (Teams → 📋 Plan, `v` switches views), in
    Telegram (team → 📋 Plan), as `plan watch`, and as a self-contained HTML file (`plan html`).
  - **Plans that change:** every `replan` is a numbered revision with its reason, kept in an
    append-only history (`plan log`); tasks changed in the latest revision are marked Δ.
  - **Honesty checks** (watchdog, once an hour per task): in progress with no activity from its owner
    (stale), owner gone, done without evidence (unverified), two tasks in progress on the same files,
    a ready task nobody has. The coordinator is told; the board shows them.
  - Only the coordinator or the operator changes the plan; an executor reports progress and evidence
    on its own task. The plan outlives the team (`$PRAMA_STATE_HOME/plans`).
- Role prompts teach the plan protocol (coordinator) and plan task reports (executors).
- README: real screenshots (rebuilt by `make screenshots` from a demo fleet) and Mermaid diagrams of
  how teams, the plan, memory, branches and the watchdog fit together.

### Changed
- Executors restarted in place keep their team prompt (and branch) like at launch.
- The agent banner shows `Alt+m` instead of `M-m` and `~` instead of the home path.

## [6.5.0] - 2026-11-01

### Added
- **Isolated teams: a git worktree and branch per executor.** A new team in a git zone (default,
  `PRAMA_SWARM_ISOLATE=1`; `swarm --shared` opts out) gives each executor its own worktree on
  `prama/<team>/<name>` from the zone's branch; the coordinator stays on it and integrates with
  `prama-agent worktree status | merge | sync | clean`. `merge` aborts on conflict and refuses a dirty
  base, so the base never stays broken; `merge --test "<cmd>"` (or `PRAMA_MERGE_TEST`) undoes a merge
  that breaks the tests. Only the coordinator or the operator merges. `swarm stop` removes clean,
  merged worktrees and keeps unmerged or uncommitted work. `PRAMA_WORKTREE_LINK` shares heavy
  directories (node_modules, .venv) with the main checkout. Menu: isolation step in the new-team
  wizard, Teams → Branches; Telegram: team → ⎇ Branches.
- Executors launched into a team now get their role prompt (bus, reports, their branch).
- Role prompts carry multi-agent practices backed by recent studies: plan with explicit dependencies
  and disjoint files, done means verified with evidence, announce shared-interface changes, merge one
  branch at a time with tests, the coordinator coordinates and does not implement.
- A coordinator can close its own team, itself last (`swarm stop <its session>`), and the operator is
  notified.

### Fixed
- `swarm stop` did not check who called it: an agent could close another team. Agents can now close
  only their own team, and only its coordinator can.

## [6.4.0] - 2026-11-01

### Added
- **English and Spanish.** The whole tool speaks both: menu, CLI, help, doctor, setup, the agents' role
  prompts and bus messages (agents report in your language) and the Telegram bot (commands in both:
  `/teams` = `/equipos`, `/alerts` = `/alertas`…). It follows the locale (`es_*` → Spanish) or
  `prama-agent lang en|es|auto` (`PRAMA_LANG`; the environment wins over config.env). The setup wizard
  asks first. English is the source language; translations live in `lib/lang/es/` (one catalog per
  module) and `tools/i18n_check.py` (part of `make lint`) fails on a missing translation, a placeholder
  mismatch or two catalogs translating the same text differently.
- **Color themes.** `prama-agent theme` lists seven (midnight, ocean, forest, ember, violet, light for
  light terminals, mono for high contrast) with swatches; a theme paints the menu, the tmux status bar
  and pane borders of every agent (regenerated and reloaded live) and the fzf inspector.
- **⚙ Preferences** in the menu (`,`): language, theme (moving through the list previews it live; esc
  restores) and mouse/touch, saved in config.env.
- **Teams screen** (`m`, ▤ Teams): every team with its agents, how many are working and its objective;
  per team: cockpit, message the coordinator, add agents, read or add to its memory, enter the
  coordinator, close it. `+` on a coordinator adds agents to its team from anywhere in the menu.
- **Shared team and zone memory**: `prama-agent memory show|add|clear|list` keeps short dated notes per
  team and per zone (`--zone-wide`) on the server, redacted, capped at `PRAMA_MEMORY_MAX_LINES`. Role
  prompts tell agents to read it at start and to record decisions; the coordinator's brief says how
  many notes are waiting. Agents write to their own team and cannot clear a memory.
- **Telegram alerts you can act on**: the watchdog's alerts (blocked, stopped, quota) arrive with
  buttons (view screen, talk, restart); team and report notifications carry theirs. New views:
  `/alerts` (agents that need you), `/daemons` (queues; queue a task), team memory (read, add a note),
  `/notify` (all · important · alerts · off) and `/mute 30m|1h|8h|24h|off` (silent delivery); also
  `prama-agent telegram alerts <level>` and `telegram mute <time>`.
- Keyboard help (`?`) grouped by task, in two columns when there is room and scrollable on a phone;
  the keybar shows the keys of what is selected, destructive ones in red; tmux keys are shown as
  `Alt+a` instead of `M-a`.
- Code of Conduct (Contributor Covenant 2.1).

### Changed
- The session list is grouped by team: the coordinator row is the team (`▍ backend · sec (2)`, one color
  per team, using the role column too) and its agents hang below with `├` / `└`, named by their last
  part (`agy`, `agy-2`).
- The repository is now `JSNN15/prama-agent` (GitHub redirects the old URLs).
- `status` aligns its columns by display width (accented headers).

### Fixed
- `LICENSE` is now the canonical Apache License 2.0 text (the previous copy differed in one word and
  lacked the appendix, so GitHub could not detect the license).
- `PRAMA_TUI_MOUSE` / `PRAMA_TUI_TICK` from config.env were ignored by the menu (read before the
  configuration was loaded).

## [6.3.0] - 2026-10-31

### Added
- **Several teams per zone.** `swarm <zone> --team <name>` creates a team with its own coordinator,
  objective and cockpit (architecture, security, docs… on the same repository); an existing name adds
  workers to that team. `prama-agent teams` (also `swarm list`, `--json`) lists them;
  `swarm stop <zone> --team <name> | --all | <coordinator>` and `cockpit <zone> --team <name>`. Named
  teams get readable session names (`prama-backend-seguridad-coord`, `…-seguridad-agy`); the zone's
  first team, `principal`, keeps the classic names. The menu's new-team wizard asks for the team name;
  Telegram lists every team and offers existing, suggested or typed names.
- **First steps for new users.** `prama-agent setup` (re-runnable; `--check` only reports): dependencies,
  each agent's sign-in, zones, default permissions, phone options. `prama-agent login [agent]` shows
  whether each CLI is signed in and opens its own login (credentials stay with the CLI).
  `prama-agent zones add|remove|scan` registers working folders under short names in `zones.conf`
  (data, never sourced), next to the zones of `config.env`. The installer and the empty menu point to
  `setup`. New guide: [docs/GETTING_STARTED.md](docs/GETTING_STARTED.md) (also in Spanish).
- `fleet status --json` includes each agent's `team`.

### Changed
- `swarm <zone>` without `--team` no longer joins an existing team silently: it creates the zone's
  `principal` team, or asks for a name when the zone already has teams.
- Teams are isolated: an agent's reports (`bus report`) and the watchdog's alerts go to its own
  coordinator; `bus assign <role>` prefers the sender's own agents, then its team, then its zone; with
  `PRAMA_FLEET_SCOPE=zone` a coordinator cannot manage, grow or stop another team's agents.

### Fixed
- `bus report` delivered to the most recently started coordinator anywhere on the server (even another
  zone's); it now goes to the reporter's own coordinator.
- A cockpit built while other cockpits were open could come out tiny on tmux 3.2 ("no space for new
  pane"): it is now built at a fixed size and then follows the attached client.
- `main` is protected (pull requests with green CI); Discussions are enabled for questions.

## [6.2.0] - 2026-10-31

### Added
- **Phone layout.** On clients narrower than `PRAMA_COMPACT_COLS` (100) the cockpit shows one agent at a
  time (zoomed pane) and the status bar becomes large tap targets: `◂` menu · `◀` previous · `☰`
  agents · `▶` next · `▦` cockpit. Back to the split view on a wide client; a zoom chosen by the
  operator is left alone. tmux hooks drive it (tmux ≥ 3.3). Inside the cockpit, next / previous
  (`Ctrl+b n/p`, `◀ ▶`) move between its panes.
- **Teams from Telegram**: `/equipos` (team status with model and quota, talk to the coordinator, view
  its screen, add a worker, close the team), *new team* (zone → workers → objective), `/cuota`.
- **Feedback channel** for prama-agent bugs: `prama-agent feedback "<what happened>"` (any agent or the
  operator), `list | show | export | close`. Reports keep their context (version, agent, model, state,
  recent bus events), are redacted, deduplicated, announced on the bus and Telegram (`/reportes`), and
  `export` produces a GitHub issue body. Every role prompt includes it; doctor and the menu show the
  open count.
- `x` on a coordinator in the menu closes its whole team with one confirmation.
- Doctor checks for mosh; the README has an "On your phone" section (mosh, compact layout, Telegram).
- Telegram bot unit tests (fake Telegram API and CLI, no network).
- CI: test matrix in clean containers (Ubuntu 22.04 / Debian 12 / Ubuntu 24.04: tmux 3.2a, 3.3a, 3.4;
  unprivileged user with a `/bin/sh` login shell), actionlint, CodeQL, OpenSSF Scorecard, SHA-pinned
  actions with Dependabot, release workflow from the tag and this changelog. Issue forms, PR template,
  CODEOWNERS, `.editorconfig`, `make test-matrix`.

### Changed
- `prama-agent update` restarts the watchdog and the Telegram bot when the version changes (they are
  long-running and kept the old code until then).
- The quick guide (`prama-agent info`) describes teams and the phone workflow.
- The menu's action rows show only their label on a phone instead of a description cut short.
- Telegram's *Enjambre* (coordinator + one executor) became *Nuevo equipo* with a choice of workers.

### Fixed
- **Agents died on launch for users whose login shell is not bash** (dash, fish): tmux ran prama's pane
  commands, which use bash quoting, with the user's shell. prama's tmux server now runs commands with
  bash (`default-shell`) while plain panes still open the user's own shell (`default-command`). Found
  by the new container matrix.
- **A coordinator could be marked BLOCKED by an alert about another agent.** The watchdog's
  "[ALERTA PRAMA] … RESOURCE_EXHAUSTED (code 429)" message, wrapped by the CLI over several lines in a
  narrow cockpit pane, matched the screen quota patterns; the coordinator then stopped receiving its
  queue. Typed messages are now skipped whole, and when an agent's hooks report it healthy the screen
  can only add pre-hook dialogs (login, trust, model). Found in production; regression tests added.

## [6.1.0] - 2026-10-30

### Added
- **Teams**: `prama-agent swarm <zone> --workers agy:3 [--coord claude] [--task "…"]` launches a
  coordinator and N workers in one step; the coordinator receives its team and the objective, and can
  grow its own team. `swarm stop <zone>` closes a team.
- **Dynamic cockpit**: one pane per team member (coordinator large on the left) plus the live bus;
  rebuilt automatically when agents join or leave. `cockpit <zone|session>`.
- **Navigation inside tmux**: `Alt+a` agent picker (teams, state, model, quota), `Alt+c` cockpit ⇄
  agent, `Ctrl+b n/p` next/previous agent; tappable `◂ MENU · ☰ AGENTES · ▦ COCKPIT` status-bar
  buttons (tmux ≥ 3.3).
- TUI: sessions grouped as teams, `s` new-team wizard, cockpit action with team picker; restart keeps
  the conversation.
- One-line installer (`curl … | bash`, per-user without root) and `prama-agent update [version]`.
- NOTICE, CITATION.cff and author information.

### Changed
- The swarm submenu was replaced by "Nuevo equipo" and "Cockpit"; `bus swarm-start` remains as a
  compatibility alias.
- `make install` without `sudo` installs for the current user.

## [6.0.0] - 2026-10-30

A rewrite focused on safety, determinism and fleet management.

### Added
- **Fleet API** (`prama-agent fleet`): `status`, `spawn`, `kill`, `model`, `edit`, `restart`,
  `presets`, `models`, `watchdog`, `hooks`, with JSON output and guard rails for agents (scope,
  maximum size, never itself, never a coordinator).
- **Agent health**: Claude Code hooks injected per session with `--settings`; Antigravity hooks through
  a named entry in `~/.gemini/config/hooks.json`. New `BLOCKED` state with a reason (`login`, `auth`,
  `credit`, `limit`, `trust`, `model`); screen detection as a fallback.
- **Quota telemetry** from the agents' status lines: 5-hour and weekly usage, reset times, context
  usage and cost, in `fleet status`, the TUI and JSON.
- **Watchdog** session: alerts coordinators and Telegram on blocked, stopped and recovered agents and
  on quota above `PRAMA_QUOTA_WARN`; delivers queued tasks when an agent is ready.
- **In-place restarts**: model, effort, preset or permission changes relaunch the agent in the same
  pane and resume the same conversation (`--resume` for Claude Code, `--conversation` for agy).
- **Presets**: reusable agent profiles with model, effort, role, prompt and a skills folder mounted as
  a plugin.
- Display-width-aware UI engine, responsive full-screen TUI, cockpit view.
- Telegram bot with one-time pairing and argument whitelists.
- OpenCode integration, **experimental** and off by default (`PRAMA_EXPERIMENTAL=1`).
- Bilingual documentation (English and Spanish), architecture guide and roadmap.

### Changed
- prama runs on its **own tmux server** (`tmux -L prama`) and never touches the user's tmux or
  `~/.tmux.conf`.
- All state moved to `~/.local/state/prama-agent` (mode `0700`); state files are data, never sourced.
- Permissions default to **ASK**; YOLO is opt-in.
- Provider secrets are applied inside the pane and never appear on a command line.

### Removed
- Kimi CLI, Gemini CLI and Qwen CLI agents.

### Fixed
- Stopping a session now terminates its whole process group, so agents that ignore `SIGHUP` (agy)
  are not left running orphaned.
- Exact tmux targets everywhere: `stop prama-claude` can no longer close `prama-claude-backend`.

### Security
- Removed the world-writable `/tmp/prama-bus` used by v5 (`doctor` cleans it up).

## [5.0.0]

Initial public release: double-buffered TUI, swarm wizard and Telegram bot.
