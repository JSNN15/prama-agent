# prama-agent guide

**English** · [Español](GUIDE.es.md) · [README](../README.md)

Everything prama-agent does, one section per topic. New here? Start with
[Getting started](GETTING_STARTED.md). Design decisions and their trade-offs: [ADRs](adr/README.md).

- [The interactive menu](#the-interactive-menu)
- [Teams and the cockpit](#teams-and-the-cockpit) · [isolated teams](#isolated-teams-a-branch-per-agent) · [assistants](#assistants-agents-that-work-for-you) · [team memory](#team-memory)
- [The live plan](#the-live-plan)
- [On your phone](#on-your-phone) · [Telegram](#telegram-control-from-your-phone)
- [Fleet management](#fleet-management) · [bringing a session back](#bringing-a-session-back) · [health and quota](#how-health-and-quota-are-collected)
- [Roles and swarms](#roles-and-swarms) · [Presets](#presets) · [LLM profiles](#llm-profiles)
- [Permissions and security](#permissions-and-security)
- [Languages and themes](#languages-and-themes) · [Configuration](#configuration)
- [Reporting bugs](#reporting-prama-agent-bugs-agents-included) · [Status and roadmap](#status-and-roadmap) · [Migrating from v5](#migrating-from-v5) · [Development](#development)

## The interactive menu

`prama-agent` with no arguments opens it. The keybar always shows the keys for what is selected (destructive ones
in red), and `?` opens every shortcut grouped by task:

| Key | Action | Key | Action |
| --- | --- | --- | --- |
| `↑↓` `jk` `1-9` | move | `↵` | enter the session / choose |
| `n` | new agent (wizard) | `s` | new team (coordinator + N agents) |
| `m` | **teams**: cockpit, message, add agents, memory, close | `+` | add agents to the selected team |
| `t` | send a task (to a coordinator: a message) | `c` | team cockpit |
| `l` | history (`less`) | `r` / `x` | restart / close (asks first) |
| `/` | filter | `f` | `fzf` inspector with preview |
| `,` | preferences: language, theme, mouse | `?` | help |
| `o` `y` `e` `p` `w` `g` | role · permissions · remote · LLM profile · worktree · background | `q` | quit |

Sessions are grouped by team: the coordinator row is the team (`▍ backend · sec (2)`, one color per
team) and its agents hang below it (`├ agy`, `└ agy-2`); `x` on a coordinator closes the whole team and
nothing else. The layout adapts to the terminal width (side by side from 100 columns, stacked on a
phone), refreshes every 2 s and supports touch and mouse wheel.

A **zone** is a named working directory, usually a repository: `prama-agent zones add backend /srv/api`
(or `setup`), `zones scan` lists the repositories not registered yet. Until you register one, every git
repository under `PRAMA_DISCOVER_ROOTS` (`/opt`, `$HOME`) is a zone.

## The ecosystem: every session, the map, and changes that reach whoever depends on them

From v7, prama also works across your Claude Code sessions, the ones it starts and the ones you start
yourself, and across your hosts. Four pieces: a Claude Code **plugin**, the **inbox**, the **ecosystem
map** and **change notices**, plus a read-only **survey** and an **audit** of the installation. Why it
is built this way: [ADR-0007](adr/0007-claude-code-is-the-platform.md).

### The plugin

```bash
prama-agent plugin install     # from this installation, for your user; no network
prama-agent plugin status
```

Its hooks run in every Claude Code session of your user on this host:

- **They record the session** in `~/.local/state/prama-agent/sessions/` (0700): its folder,
  application, state, last line and Remote Control link. The last line is stored without secrets.
- **They give it context at start**: its place in the ecosystem map (application, tier, what it exposes,
  who uses it, open notices).
- **They name it `<app>@<host>`**, unless you named it, so the claude.ai and phone lists say where each
  session works. Your first prompt completes the name: `backend@app-1 · Fix the login page`.

Without `prama-agent` on PATH the hooks do nothing. They add no dependency and no network access.

The plugin also brings four skills that Claude uses when they apply:

| Skill | What it does |
| --- | --- |
| `prama-onboard` | Sets up a host: the audit, a few questions, the map, the plugin, and a report of what is missing |
| `prama-survey` | Reads the host and reconciles it with the map |
| `prama-ecosystem` | Plans work with the map: tier, contracts touched, consumers, verification |
| `prama-notify` | Announces a change to the applications that depend on it, and handles notices addressed to you |

It also brings the `/prama:inbox` command.

### The inbox

```bash
prama-agent inbox              # this host, plus PRAMA_HOSTS
prama-agent inbox --watch      # refreshed every 10 s
prama-agent inbox --json       # for scripts and agents
```

Every session, most urgent first:

| State | Meaning |
| --- | --- |
| **needs you** | waiting for an answer (its turn ended on a question), a permission or an input |
| **blocked** | stopped by an error, such as a usage limit, auth or credit |
| **finished** | its turn ended and you have not answered since |
| **waiting CI** | running `gh pr checks` / `gh run watch`, in the foreground or the background |
| **background** | its turn ended with background tasks still running |
| **working** · **idle** | in a turn, or open with nothing pending |
| **gone** | its process ended without closing |

Each row shows its last line and its Remote Control link, so you can open it from the phone.

**Other hosts.** `inbox --host <alias>` (or `PRAMA_HOSTS="app-1 data-2"` in `config.env`) runs
`prama-agent inbox --json --local` on that host over **your own** SSH, with the keys and
`~/.ssh/config` you already use. prama stores no credentials. To hold a key to exactly that command, add
this to the remote host's `~/.ssh/authorized_keys`:

```
restrict,command="PATH=$HOME/.local/bin:$PATH prama-agent inbox --json --local" ssh-ed25519 AAAA… inbox-from-laptop
```

When an agent asks for the inbox, the other hosts' rows come without their text (last line, prompt):
text written on another host is not something an agent here should read as instructions.

### The ecosystem map

One git repository, or a folder inside one, holds what runs where and who depends on whom. An existing
documentation project can host it. There is one map for the whole ecosystem; each host keeps a clone.

```bash
prama-agent eco init ~/docs-repo/ecosystem   # lays out apps/, hosts/, notices/ and the format
prama-agent eco show [app]                   # applications, tier, host, who uses them
prama-agent eco where                        # this folder's application
prama-agent eco consumers backend db:main.orders
prama-agent eco check [--survey file.json]   # consistency, and drift against a host survey
prama-agent eco check --against inventory.yaml   # compare with an inventory you already have (writes nothing)
prama-agent eco import inventory.yaml [--dry-run] # start the map from it: only the entries it lacks
prama-agent eco sync                         # git pull --ff-only (a cron line keeps each host up to date)
```

Each file starts with flat `key: value` lines; the map's README has the format.

| File | Holds |
| --- | --- |
| `apps/<id>.md` | `host`, `tier` (production, prototype or poc), `path`, `repo`, `exposes` (api:/v1/*, db:main.orders, queue:…), `consumes` (`<app>/<item>`), `crons`, `deploy`, `verify`, `logs`, `docs` |
| `hosts/<id>.md` | `address`, `aliases`, `tier`, `role` |
| `notices/<id>.md` | the change notices |

**How production changes are made.** A session on a production application is told to change it only
through a pull request with green CI and the deploy pipeline. Many applications have no CI: deploying is
restarting a container with a bind mount, checked by hand. When the application says how it deploys
(`deploy: git pull in /opt/lims, then docker restart lims`), its sessions are told that path instead, and
`verify:` (`curl -fsS http://localhost:8080/health`) is the step they run afterwards and report. A
production application with `deploy` but no `verify` is told to ask how a deploy is checked; `eco check`
warns about it, and notes production applications with no `deploy`.

A folder belongs to an application by its path on its host. A clone anywhere else belongs to it by its
git remote, so work done on one server for an application deployed on another still finds its place.

A fact goes in the map once. Project READMEs link to it instead of repeating it: that is what keeps
documentation on several hosts from drifting. **Treat the map as code.** Every session reads it, so
production maps change through pull requests. Only short front-matter fields and notice titles reach a
session's context, framed as data and without control characters.

**An inventory you already have.** A service manifest or a server list keeps its place: `eco check
--against <file>` compares it with the map and lists what one has and the other lacks, and where host,
path or tier disagree, without writing anything. It reads JSON, or YAML with python3's PyYAML or `yq`, in
these shapes: `apps`, `services` or `applications`, and `hosts` or `servers`, each a list or a mapping
keyed by id; or a bare list of applications. Fields are `id` (or `name`, or the key), `host` (or
`server`), `path` (or `dir`), `tier` (or `env`), and the map's own names. `eco import <file>` starts a map
from it: one file for each entry the map lacks, never one that exists, ids that are not safe file names
skipped, values on one line. Review the files and commit them by pull request.

### Change notices

```bash
prama-agent notice new --from backend --contract db:main.orders --title "orders.total is now decimal" --body -
prama-agent notice list [--app sync] [--json]
prama-agent notice show <id>
prama-agent notice ack <id> --app sync
prama-agent notice close <id>
```

1. **Open the notice.** Without `--affects`, the consumers come from the map. The notice is a file in
   the map: commit it.
2. **The consumers see it.** Each affected application's sessions see it in their context when they
   start, until that application acknowledges it.
3. **Their live sessions are told.** The `prama-notify` skill also messages them with Claude Code's own
   cross-session messaging (`ListAgents` / `SendMessage`, over Remote Control).

Git is the record, and the message is the nudge. A message from another session is never your
approval: Claude Code does not count it as consent, and the skills say so too.

### In a small team

- **Each person signs in to Claude Code with their own account** (a seat on a Team or Enterprise plan),
  and has their own user on each host.
- **Shared through git:** the map, the notices and the plugin. Every session of every person starts with
  the same context, and a notice one person opens shows up in another's session when they open the
  affected application. An organisation can pin the plugin from an approved marketplace with Claude
  Code's managed settings.
- **Per person:** the inbox (your sessions, your SSH), Remote Control links, and Claude Code's messages
  between sessions, which only travel between sessions of the same account. Between people, notices are
  the channel, and the map's pull requests are the review.

### Survey and audit

- **`prama-agent survey [--json] [--roots "/opt /srv"]`** reads this host without changing it:
  - repositories, with their remote, branch, uncommitted files, stack and docs;
  - services and timers outside the operating system's own, cron entries and containers, with their bind
    mounts (only where each comes from and where it goes);
  - listening ports, with hints for databases and queues;
  - nginx, Apache and Caddy sites, and the tools installed;
  - the privileges of the user it runs as.

  It counts `.env` files without opening them, and redacts credentials in cron lines and remote URLs.
- **`prama-agent audit [--json] [--strict]`** reports this installation's security posture:
  - the version and whether it is a release;
  - whether prama launches agents here, or the host is context only (`PRAMA_LAUNCH=0`);
  - the user's privileged groups;
  - the host policy, yolo, providers, merges, Remote Control and Telegram;
  - the files copied into worktrees: none by default, and a warning when they hold secrets (`.env`, keys);
  - zones, and their worktrees, inside a running container's bind mount: a warning, since a merge there
    is a deploy (`zones add` says so too, and `eco check --survey` flags a production application served
    that way with no `deploy:`);
  - Claude Code's default mode and whether `isolatePeerMachines` is on (a warning on a host the map calls
    production: a `hosts/<id>.md` or an application there with `tier: production`);
  - the plugin, the private state, and the map's repository;
  - where prama connects.

  [SECURITY-REVIEW.md](SECURITY-REVIEW.md) explains each check, for whoever approves the installation.
  On a context-only host, privileged groups and yolo are reported as information, not warnings: they are
  the same risk as any Claude Code session of that user, since prama launches no agents there.

## Teams and the cockpit

```bash
prama-agent swarm backend --team arquitectura --workers agy:2 --task "Split the billing module"
prama-agent swarm backend --team seguridad --workers agy:1,claude:1 --worker-model gemini-4-carbon-medium
prama-agent swarm backend --team docs --workers agy:1 --task "Document the public API"
prama-agent swarm backend --team billing --workers auto --task "…"   # the coordinator picks agents and models
prama-agent swarm backend --team billing --workers ask --task "…"    # …or proposes them before launching
prama-agent teams                                 # every team: zone, name, coordinator, agents, objective
prama-agent cockpit backend --team seguridad      # live split view of one team
prama-agent swarm stop backend --team docs        # close one team (coordinator + its agents)
```

**Several teams per zone.** Each team has a name unique in its zone, its own coordinator, objective
and cockpit, and they never mix: an agent's reports and alerts go to its own coordinator, `bus assign
executor` from a coordinator picks one of its own agents, and a coordinator cannot manage, grow or stop
another team. `swarm` with an existing team name adds workers to it; without `--team` it creates the
zone's `principal` team, or asks for a name if the zone already has teams.

**Who picks the executors.** With `--workers auto` (or "🧭 The coordinator chooses" in the menu) the
team starts with its coordinator alone: it plans, checks `prama-agent fleet agents` (the installed
accounts, how much quota each has left, when it resets and whether it is blocked) and launches the
cheapest agent and model that fits each task. With `--workers ask` it proposes the team and waits for
your OK. Quota is per account and prama remembers it after the sessions close, so a coordinator does
not launch agents on an exhausted account.

The coordinator receives the list of its team and the objective as soon as it is ready, delegates
through the bus and can grow its own team (`swarm <its zone> --workers agy:2`), switch models or close
agents.

The **cockpit** shows the coordinator on the left, its agents stacked on the right and the live bus
below; it is rebuilt when agents join or leave, and whoever is watching it stays in it. Agents outside
any team have a cockpit of their own (`prama-cockpit-<zone>-solo` when the zone has teams). Inside
prama's tmux, from any agent or from the cockpit:

| Key | Status-bar button | Action |
| --- | --- | --- |
| `Alt+m` | `◂ MENU` | back to the menu (agents keep running) |
| `Alt+a` | `☰ AGENTS` | agent list (teams, state, model, quota): jump to any agent or cockpit |
| `Alt+c` | `▦ COCKPIT` | team cockpit ⇄ the agent in focus |
| `Alt+o` | `▲ 2 <name>` / `★ <name>` | [what needs you](#what-needs-you), the next one on each press; with nothing pending, your newest [assistant](#assistants-agents-that-work-for-you) |
| `Ctrl+b n` / `Ctrl+b p` | `▶` / `◀` (phone) | next / previous agent; inside the cockpit, the next / previous pane |
| `Ctrl+b z` | | zoom the focused cockpit pane |
| `Alt+1` … `Alt+9` | | go straight to agent 1…9, in the agent list's order |
| `Ctrl+b Space` | right click | a menu with every action above, each with its key: nothing to remember, no Alt needed |
| `Ctrl+b ?` | `?` | the shortcuts, inside the agent |

Every button shows its key (`◂ MENU Alt+m`, `☰ AGENTS Alt+a`, `▦ COCKPIT Alt+c`). Keys are configurable
(`PRAMA_MENU_KEY`, `PRAMA_NAV_KEY`, `PRAMA_COCKPIT_KEY`, `PRAMA_ASSIST_KEY`; `PRAMA_JUMP_KEYS=0` leaves
`Alt+1…9` to the agent); the buttons work by touch in Termius, Blink or any terminal with mouse support.
A right click opens prama's menu instead of tmux's own (whose Kill and Respawn would lose the agent's
conversation); an application that asked for the mouse still gets its clicks. Run inside your own tmux,
prama keeps its bar and buttons.

**Alt does nothing?** On a Mac the Option key types characters (µ, å…) unless the terminal sends it as
Meta: Terminal › Settings › Profiles › Keyboard › "Use Option as Meta key"; iTerm2 › Profiles › Keys ›
Left Option key › Esc+. Without that, `Ctrl+b Space` does everything.

From the command line, `attach`, `logs` and `capture` also take an agent's number in that list or a unique
part of its name (`prama-agent attach 3`, `prama-agent logs rev`). Commands that close or type (`stop`,
`send`), and agents, always need the exact name.

### What needs you

The status bar shows `▲ 2 <first>` (`▲2` on a phone) when agents cannot move without you:

- a dialog waiting for your answer;
- a block a person has to clear (login, credit, a folder to trust, a model);
- a stopped agent nobody else handles: one with no coordinator running, or an assistant.

A usage limit counts only when no running coordinator can act on it (none, or one stopped too): otherwise
it clears by itself and the coordinator is told.

`Alt+o`, or a tap on `▲`, takes you there: the most urgent first, the next one on each press, and the
assistant that called after those. Inside a cockpit it moves the focus and you keep the team view.

A new one also rings the terminals you have attached, with a bell and an OSC 9 notification, unless that
terminal is already on the agent. There is at most one ring every `PRAMA_TERMINAL_NOTIFY_GAP` seconds
(30), and `PRAMA_TERMINAL_NOTIFY=0` turns it off. Whether it makes a sound or shows a notification
depends on your terminal. prama's menu is not attached to tmux, so it does not ring; its list shows each
agent's state.

### Isolated teams: a branch per agent

Several agents editing one folder overwrite each other. So a new team in a git zone is **isolated**:
each executor works in its own git worktree (outside the repository) on branch `prama/<team>/<name>`,
created from the branch the zone is on; the coordinator stays on that branch and integrates.

```bash
prama-agent swarm backend --team sec --workers agy:2        # isolated (default; --shared to opt out)
prama-agent worktree status backend --team sec              # each branch: to merge, uncommitted, behind
prama-agent worktree merge prama-backend-sec-agy --test "pytest -q"   # lands only if the tests pass
prama-agent worktree sync prama-backend-sec-agy-2           # bring a branch up to date with the base
```

- `merge` refuses a dirty base checkout, and **aborts on conflict**: the base never stays broken; the
  executor runs `worktree sync`, resolves in its own worktree, commits, and the coordinator merges again.
  With `--test` (or `PRAMA_MERGE_TEST`) the merge is made and tested apart, in the repository's integration
  worktree (`.prama-worktrees/<repo>/.integration`, full output in `.integration.log`), and the base only moves,
  by fast-forward, to a commit that passed. While the tests run nothing changes in `main` or in the zone's
  folder. Merges into a repository run one at a time. Tests run from another folder, so anything that
  depends on the folder's name has to be set explicitly (for `docker compose`, a `name:` at the top of the
  file; then a test that runs `up` from there acts on the real project too). What git ignores (dependencies,
  caches) stays there between merges, so install them there once or in the test command (`PRAMA_WORKTREE_LINK`
  does not apply: a linked folder can point into the code from before the merge). Anything else is removed,
  and a process the tests leave behind is ended unless it detaches itself.
- Only the coordinator (or you) merges; an executor only commits to its branch and syncs itself.
- Role prompts carry the protocol: executors commit with evidence, coordinators split work by files,
  merge one branch at a time and ask the others to sync.
- `swarm stop` removes the worktrees that are clean and merged and **keeps** any with unmerged or
  uncommitted work (`worktree clean` does the same later). What counts as merged is checked on what
  exists: the worktree's own commits too, even if its branch was renamed or deleted.
- A worker closed with `fleet kill` keeps its branch and worktree: `worktree status` still lists it
  (by branch), and `worktree merge prama/<team>/<name>` integrates it.
- An executor the coordinator adds with `fleet spawn` also gets its own worktree.
- Dependencies: each worktree is a fresh checkout. No file is copied into it by default: an executor that
  needs a `.env` gets it from you, or you list it in `PRAMA_WORKTREE_COPY_FILES=".env"` (copied `chmod 600`
  into each worktree and into the tree where merges are tested, so `audit` warns about it);
  `PRAMA_WORKTREE_LINK="node_modules .venv"` shares heavy directories with the main checkout instead
  of reinstalling them; otherwise executors install what they need.
- In the menu, the new-team wizard asks *a branch per agent* or *shared folder*, and **Teams →
  Branches** shows the state of every branch; in Telegram, team → **⎇ Branches**.

### Assistants: agents that work for you

Executors work for the coordinator. An **assistant** works for you: the coordinator (or you) launches
it with a brief, and you talk to it directly while the team goes on building. A guide to the
codebase, help using the project's CLI or services, marketing copy, research: the coordinator decides
which kinds the work needs.

```bash
# what a coordinator runs (or you)
prama-agent fleet spawn claude backend --role assistant --name guia \
  --brief "Help the operator run and debug the backend's CLI. Read-only: changes go to the coordinator." --plan
```

- **You are told, your screen is not moved.** The status bar shows `★ guia` (tap it, or press
  `Alt+o`), every terminal attached to prama gets a message, and Telegram a notification with
  **💬 Talk**. Keys typed in one agent must never land in another, so prama does not switch your
  screen by itself; `PRAMA_ASSIST_OPEN=switch` does it when you have been idle for
  `PRAMA_ASSIST_IDLE` seconds (60). The agent list (`Alt+a`) shows assistants first, starred.
- **Its brief is its system prompt** (Claude; agy gets it as its first message), kept beside its state:
  restarts and model changes keep it. It knows it works for you, stays within its brief and its
  folder, and sends what needs the team (a code change, a bug, a decision) to the coordinator with
  `bus report`, which the coordinator turns into tasks.
- **Nobody types over you.** While you are typing in an agent (attached or from the cockpit), bus
  messages to it wait in its queue: `PRAMA_HUMAN_HOLD` seconds after your last key (20), or
  `PRAMA_ASSIST_HOLD` (180) for an assistant. The watchdog delivers them afterwards.
- **What you type there is yours.** Other agents cannot read an assistant's screen with `logs` /
  `capture` (you might paste a key into it); `PRAMA_ASSIST_PRIVATE=0` allows it.
- A plan task an assistant holds is never flagged stale: it waits for you. `--plan` makes an assistant
  read-only; `--worktree <branch>` gives one that writes code its own branch.
- **Agent types.** The coordinator decides which kinds of agents its work needs and saves each once,
  then launches it by name; you see them with `prama-agent fleet type list --zone <zone> --team <team>`:

  ```bash
  prama-agent fleet type add cli-guide --role assistant --agent claude --model sonnet --plan \
    --brief "Help the operator use the backend's CLI; changes go to the coordinator."
  prama-agent fleet spawn --type cli-guide --name guia --brief "Today: the deploy commands"
  ```

  A type holds a role (`assistant`, `executor`, `reader`), an agent, a model and effort, read-only or
  not, and a brief; it lives in the team's private state and holds no tools, MCP servers or skills
  (presets, which you write, can).

### Team memory

A conversation dies with its agent (a restart, a model change, a quota); the team's decisions should not.
Every team has a shared memory of short, dated notes, and every zone one shared by all its teams:

```bash
prama-agent memory show backend --team sec        # the zone's notes, then the team's
prama-agent memory add backend --team sec "JWT keys rotate daily; never log them"
prama-agent memory add backend --zone-wide "Python 3.12, FastAPI, tests with pytest -q"
prama-agent memory                                # every memory: zone, team, notes, last change
```

The agents use it themselves: their role prompt tells them to read it when they start and to record
decisions, conventions and where the work stands with `prama-agent memory add` (an agent writes to its
own team). The coordinator's brief says how many notes are waiting, so a restarted coordinator or a new
worker picks the work up where it was. Notes live on the server (`~/.local/state/prama-agent/memory`,
mode `0700`), redacted like bug reports, newest `PRAMA_MEMORY_MAX_LINES` (200) kept; only the operator
can clear one. The menu (**Teams → Team memory**) and Telegram (**🧠 Memory**) show and add notes too.

## The live plan

You should not have to ask the coordinator what it is doing. It keeps the team's plan with one-line
commands, prama shows it live, and the watchdog checks it against what the agents actually do.

```bash
prama-agent plan add "Rotate the JWT keys" --deps T1 --est 90m --scope "src/auth/keys.py" --accept "Keys rotate daily, old tokens still verify" --check "pytest tests/auth"
prama-agent bus assign prama-backend-sec-agy "Rotate the keys, no downtime" --task T2   # T2 → in progress
prama-agent bus report "14 passed @3f9c2a1" --task T2                                     # (executor) T2 → review
prama-agent plan done T2 --evidence "pytest tests/auth: 14 passed"
prama-agent plan verify T2 --done            # prama runs T2's --check on the agent's branch: pass → done ✓
prama-agent plan replan "The audit asks for rate limiting first"                          # r2, kept in the history
prama-agent plan backend --team sec            # board  ·  plan timeline  ·  plan log  ·  plan html
```

- **Board and timeline, live**: in the team's cockpit (a pane of its own), in the menu (**Teams →
  📋 Plan**, `v` switches views), in Telegram (team → **📋 Plan**) and as a self-contained HTML file.
- **Made for plans that change**: every re-plan is a numbered revision with its reason, marked on the
  timeline (↻) and on the tasks it touched (Δ); the history is never rewritten.
- **Checked, not claimed.** `--accept` says in words what the task has to achieve and is never executed;
  `--check` is the command that proves it. There are three ways to verify a task, because not all work has
  a command:
  - **A command.** `plan verify T2` (or `plan done T2 --verify`) runs `--check` where the work is, the owner's
    worktree in an isolated team, and records the exit code and the commit: a pass shows as **✓ checked by
    prama**; a failure shows as **✖**, reopens a task that was marked done and reaches Telegram. At a terminal,
    the operator confirms the command before it runs.
  - **The merge gate.** `worktree merge --test` records its result on that branch's open tasks, on its own.
  - **A reading.** For documents, analysis or decisions, `plan accept T2 "<what was read>"` records who read
    it and on which commit (**☑ read by someone**). A task's owner cannot accept its own work; the operator's
    word is recorded as theirs.

  Any of these stops counting when the work or the task changes: reopening or changing the title, files,
  `--accept` or `--check` clears it, and a commit afterwards on the owner's branch (or, with no branch of its
  own, to the task's declared files) shows it as **↻ changed after that**. Evidence written by hand
  (`--evidence`) is kept for what it is, a claim; the text of a `bus report` is history, not evidence; *done*
  with no evidence at all is **unverified**.
- **Flags derived from what the agents actually do**: a task *in progress* with no terminal activity
  from its owner for `PRAMA_PLAN_STALE_MIN` (20) minutes is **stale**, one whose owner is gone is an
  **orphan**, two tasks in progress whose declared file scopes overlap are **overlapping**, and a task
  whose dependencies are done but nobody has is **ready**. The watchdog tells the coordinator and
  Telegram, once an hour per task and kind.
- Only the coordinator (or you) changes the plan; an executor moves its own task (progress, report).

How a task moves:

```mermaid
%%{init: {"theme":"base","themeVariables":{"fontFamily":"ui-sans-serif, system-ui","primaryColor":"#e0f2fe","primaryBorderColor":"#0284c7","primaryTextColor":"#0f172a","lineColor":"#64748b","edgeLabelBackground":"#ffffff"}}}%%
stateDiagram-v2
  direction LR
  [*] --> todo: plan add
  todo --> doing: bus assign --task · plan start
  doing --> review: bus report --task
  review --> doing: changes requested
  review --> done: plan done --evidence
  doing --> blocked: plan block
  blocked --> doing: unblocked
  todo --> dropped: plan drop
  doing --> dropped: plan drop
  done --> [*]
  note right of doing
    the watchdog flags it as stale
    when its owner shows no activity
  end note
  note right of done
    without evidence it shows as
    unverified until it gets one
  end note
```


A task, from plan to `main`:

```mermaid
%%{init: {"theme":"base","themeVariables":{"fontFamily":"ui-sans-serif, system-ui","actorBkg":"#a855f7","actorTextColor":"#ffffff","actorBorder":"#7e22ce","signalColor":"#475569","signalTextColor":"#0f172a","noteBkgColor":"#fef3c7","noteBorderColor":"#f59e0b","activationBkgColor":"#e0f2fe"}}}%%
sequenceDiagram
  autonumber
  actor You
  participant C as ❖ Coordinator
  participant P as 📋 Plan
  participant E as ✦ Executor (own branch)
  participant G as ⎇ git main
  participant W as 🛡 Watchdog
  You->>C: swarm backend --team sec --task "Harden auth"
  C->>P: plan add T1…T5 (deps, files, estimate, check)
  C->>E: bus assign … --task T2
  Note over P: T2 → in progress (owner agy)
  E->>E: code + tests, commits on prama/sec/agy
  E->>C: bus report "14 passed" --task T2
  Note over P: T2 → review
  C->>G: worktree merge agy --test "pytest -q"
  alt tests pass
    G-->>C: merged into main
    C->>P: plan verify T2 --done (runs its --check: ✓)
  else tests fail or conflict
    G-->>C: merge undone, main unchanged
    C->>E: fix it · worktree sync
  end
  W-->>C: T4 shows no activity for 20 min
  W-->>You: 📱 alert with [View] [Talk] [Restart]
```

## On your phone

The cockpit is at its best on a tablet or a computer, and it is designed to work on a phone too:

- **Compact layout, automatic.** On a screen narrower than `PRAMA_COMPACT_COLS` (100 columns) the
  cockpit shows one agent at a time, full screen, and the status bar turns into large tap targets:
  `◂` menu · `◀` previous · `☰` agents · `▶` next · `▦` cockpit. Rotate to landscape or open the same
  session on a computer and the split view comes back. A zoom you chose with `Ctrl+b z` is left alone.
  (tmux ≥ 3.3; with 3.2, zoom by hand with `Ctrl+b z`.)
- **The menu adapts** to the width: a single column, short labels, the live preview of the selected
  agent below the list.
- **Use mosh.** It keeps the connection through Wi-Fi ↔ mobile data changes, tunnels and a locked
  screen, where SSH drops. On the server: `sudo apt install mosh` and open UDP 60000-61000; on the
  phone, Termius or Blink: `mosh user@server -- prama-agent`. `prama-agent doctor` tells you whether
  mosh is available.
- **Remote Control for a conversation.** An agent launched with `--remote` shows up in the Claude app:
  you read it and answer it there, with no terminal.
- **Telegram, optional, for a quick look.** Team status, quota, talking to the coordinator or closing a team
  takes two taps from the bot (see below). Without it prama has no way of reaching you when no terminal
  is attached and no agent can tell you.

## Fleet management

The fine-grained API behind teams, available to you and to a coordinator; add `--json` for machine
output.

```bash
prama-agent fleet status --json              # state, block reason, model, preset, queue, quota
prama-agent fleet spawn agy backend --preset cheap --task "Add tests for utils/date.ts"
prama-agent fleet model prama-claude-backend-2 sonnet      # same pane, same conversation
prama-agent fleet edit  prama-claude-backend-2 --effort high --preset reviewer
prama-agent fleet restart <session> · fleet kill <session> · fleet restore [<session>] · fleet agents · fleet presets · fleet models agy
prama-agent fleet hooks status               # health hooks per agent CLI
```

- **Watchdog.** An internal session starts with the first agent and stops when the fleet is empty. It
  alerts the agent's team coordinator and Telegram, if configured, when an agent becomes blocked,
  stops, recovers or crosses the quota threshold, and delivers queued tasks once the agent is ready
  again. Problems of a coordinator itself, or of an agent outside any team in a zone with several
  teams, go to you (Telegram) only: no other team hears about them.
- **Guard rails for agents** (against mistakes; see *Permissions and security*). An agent cannot act on itself or on a coordinator, only within its
  scope (`PRAMA_FLEET_SCOPE=zone|children|all`), and `spawn` honours `PRAMA_FLEET_MAX`. The same rules
  apply when an agent uses the top-level commands (`stop`, `restart`, `send`, a direct
  `prama-agent <agent> <zone>` launch, which can never create a coordinator); `stop --all` is yours
  only. Every action is logged on the bus.
- **Dialogs are yours.** A session showing a permission or a question is `WAITING`: nothing is typed into
  it, because in Claude Code Enter on a permission dialog means *Yes*. Its messages wait in the queue, an
  agent can never answer it, `prama-agent send` refuses unless you add `--force`. It shows at once under
  [what needs you](#what-needs-you), and if it stays open `PRAMA_WAIT_ALERT` seconds (120) you are also
  told with a message.
- **Restarts keep the configuration.** `prama-agent restart`, `fleet restart` and Telegram's restart
  button relaunch the agent in the same pane from its saved spec (model, preset, permissions changed
  with `fleet edit` included) and resume its conversation; a Claude conversation that never got a
  message starts fresh with the same id.
- **Model changes never touch your defaults.** prama restarts the agent with `--model` instead of
  typing `/model`, which in Claude Code also rewrites your global default. agy model ids are
  validated against `agy models`, since agy silently falls back to its default on unknown ids.

### Bringing a session back

A session can end without anyone closing it through prama: a crash, a `tmux kill-session`, a reboot.
prama keeps a copy of each session's spec (model, permissions, team, worktree, brief, conversation id),
so nothing is lost with it:

```bash
prama-agent restore                 # what can come back, and how each one ended
prama-agent restore prama-claude-backend     # that one: same spec, same folder, same conversation
prama-agent restore --all           # everything that ended by itself, coordinators first
```

- **You are told.** When a session ends and nobody closed it through prama, the watchdog tells its
  coordinator, your terminals and Telegram, once, with the command to run. Closing it with
  `fleet kill`, `stop`, `swarm stop` or its own menu raises no alert, and it can still come back if
  you change your mind. A rebooted server has no watchdog yet to tell you: the menu shows
  `↺ Restore` first (one Enter brings everything back) and `prama-agent status` shows what ended.
- **It comes back as it was.** Its queued tasks are still there, a member rejoins its team (restore the
  coordinator first; `--all` does) and an agent launched through a team gets its role prompt again.
- **It refuses rather than guess:** when another process still uses the conversation (two writers would
  corrupt it), when the session would run in another folder (its CLI would not find the conversation),
  and for daemons, whose task is not saved. A Claude agent that never got a message starts fresh.
- An agent can bring back only an agent it launched itself, never a coordinator. The newest
  `PRAMA_CLOSED_KEEP` (30) sessions stay saved, in the private state directory.

### How health and quota are collected

| | Claude Code | Antigravity (`agy`) |
| --- | --- | --- |
| Hooks | `SessionStart`, `UserPromptSubmit`, `Stop`, `StopFailure`, `Notification`, … injected per session with `--settings` | `SessionStart`, `PreInvocation`, `Stop` (error text classified) |
| Where | session only; `~/.claude` is not modified | one named entry, `prama-agent`, in `~/.gemini/config/hooks.json` (agy has no per-session hooks); a no-op outside prama panes; `fleet hooks uninstall` removes it |
| Quota | status line `rate_limits` (5 h / 7 d) | status line `quota` buckets of the active model family |
| Resume | `--session-id` / `--resume <id>` | `--conversation <id>` (id reported by the hooks) |

The hooks decide whether an agent is **blocked** and why. Whether it is idle or working is still read
from its screen, which also catches the dialogs shown before hooks run (login, folder trust, model
picker). If you already use a custom Claude Code status line, prama chains it.

### What the watchdog tells agents, and when

Every message typed into a coordinator costs it a turn over its whole context, so the watchdog says
little, and once:

- **A block or a stop is told after `PRAMA_ALERT_GRACE` seconds (90).** Server errors and limit blips
  that clear by themselves within that time are never told, and neither is their recovery: "recovered"
  goes only to whoever heard about the problem. An agent closed on purpose is gone before then. One that
  keeps falling back (blocked, working a few seconds, blocked again) counts from the first time, and the
  same problem is not told again for `PRAMA_ALERT_REPEAT` seconds (30 min).
- **A busy agent gets its notes together.** While it works (or is blocked), the watchdog's notes wait in
  one digest, each note once (the newest `PRAMA_DIGEST_MAX`, 12), and arrive as a single message when it
  is back at its prompt.
- **Plan notes:** all of a pass's notes in one message, at most one per task and kind an hour, and the
  same note again only when the task changed or after `PRAMA_PLAN_REPEAT` seconds (6 h). They are logged in the bus as `plan` events.
- **Quota:** one warning per account and window (the window is named by its reset time, kept on disk), so
  neither a dip below `PRAMA_QUOTA_WARN` nor a watchdog restart repeats it.
- Claude Code's "run /login to restore Remote Control" is not a block: the agent keeps working.

The watchdog also publishes each agent's state every pass (`PRAMA_STATE_VIEW_TTL`, 15 s), so the agent
list, `status`, `bus status` and `fleet status` show the fleet without reading every screen. Nothing that
types into an agent trusts that copy: delivery always reads the screen.

## Roles and swarms

| Role | Purpose |
| --- | --- |
| `✦ executor` | implements and tests; reports with `prama-agent bus report` |
| `❖ coordinator` | plans, delegates with `bus assign`, manages the fleet |
| `◉ reader` | read-only reviewer: plan mode, which it cannot leave; it answers with `bus report` |
| `♺ daemon` | works through a task queue in a loop (`--loop 60 --task "…"`) |
| `★ assistant` | works for you: you talk to it, it reports to its coordinator (`--brief "…"`, see [assistants](#assistants-agents-that-work-for-you)) |

```bash
prama-agent bus assign prama-agy-backend-2 "Implement /health and run pytest"
prama-agent bus assign executor "…"              # by role: the most recent executor
prama-agent bus report "Endpoint ready; 18/18 tests pass"
prama-agent bus watch                            # live events
```

`assign` takes an exact session name or a role and never matches partially; a role only reaches the
sender's own team (or, for an agent outside teams, its zone). Text is only typed into agents that are
ready or working, never into a plain shell; anything else is queued (Maildir queues, multi-consumer
safe) with its sender (`[TASK FROM <session>]`), and the watchdog delivers it once the agent is ready.
Control characters are never typed. A usage limit whose reset is known holds the agent and its queue until
that reset: then it is told to carry on, ahead of what was queued. Without a known reset it is retried after
`PRAMA_BLOCK_TTL` (15 min). `prama-agent send` types the text as is, without those rules, and refuses when the
agent stopped and its pane is a shell (the text would run as a command; `--force` for the operator).
`assign` tells you it typed the task;
add `--wait [seconds]` when the next step depends on it: it returns once the CLI's own hook saw the prompt
submitted, and exit code 3 when it was only typed or queued (it never sends again: a timeout does not prove
the message was lost).

agy has no system-prompt flag, so a new agy conversation gets its role prompt (bus, team, branch,
plan) as its first message; a resumed one already has it.

## Presets

`--preset <name>` applies an agent, model, effort, role, extra prompt and a skills folder in one go.
Bundled: `reviewer` (Claude, read-only), `architect` (Claude, extra-high effort) and `cheap` (agy Flash
for mechanical work). Your own go in `~/.config/prama-agent/presets/<name>.env`; a `SKILLS_DIR` with
`<skill>/SKILL.md` folders is mounted as a plugin for that agent only. See
[presets/README.md](../presets/README.md).

## Permissions and security

| Mode | Flag | Behaviour |
| --- | --- | --- |
| **ASK** (default) | `--ask` | the agent asks before each action |
| **PLAN** | `--plan`, `--role reader` | the CLI's native read-only mode |
| **YOLO** | `--yolo`, `PRAMA_SKIP_PERMISSIONS=1` | no confirmations; for isolated servers you control |

Design guarantees (details in [docs/ARCHITECTURE.md](ARCHITECTURE.md)):

- A **dedicated tmux server**; your own tmux sessions and `~/.tmux.conf` are never touched.
- Runtime state lives in `~/.local/state/prama-agent` (mode `0700`); nothing in `/tmp`.
- State, queues and events are data: never `source`d or `eval`ed. (Configuration files are sourced
  on purpose; `plan verify` runs the coordinator's `--check` command after showing it.)
- API keys never appear on a command line (`ps`); they are applied inside the agent's pane.
- Exact tmux targets: stopping `prama-claude` never closes `prama-claude-backend`.
- Stopping a session sends TERM, then KILL, to each pane's process group, so an agent that ignores
  `SIGHUP` does not survive it. When a pane's terminal goes away by other means (its session closed
  from tmux, or the whole tmux server gone), its supervisor ends the agent the same way: no agent keeps
  running where nobody can see or stop it.
- A reader cannot ask to leave plan mode (Claude: without `ExitPlanMode`), and the plan approval
  counts as a dialog: nothing is typed over it, and no agent can answer it.
- **An agent never grants more than it has.** It cannot launch or edit another agent with more
  permissions than its own, nor pass the CLI it launches a permission flag or anything that runs or
  reaches things without a prompt (`--mcp-config`, `--plugin-dir`, `--plugin-url`, `--add-dir`,
  `--agents`, `--agent`, `--setting-sources`, `--bare`), nor launch or `fleet edit` an agent with a preset
  that pre-approves tools or brings those in: that is the operator's to give.
- **Configuration files run only when they are safe:** owned by you or root and not writable by others
  (by their group only when it is your own group; anything else is ignored, with a warning).
- **The host's word holds:** what `/etc/prama-agent/config.env` says about `PRAMA_ALLOW_YOLO=0` and
  `PRAMA_PROFILES` is read from that file as plain `KEY=value` lines, after every config ran, so a user's
  file that sets variables cannot loosen it. If the host file is ignored (others can write it, or it
  cannot be read), or sets one of those keys in a way that is not a plain line, that policy applies at
  its strictest: no yolo, only the default provider. Like every rule here this is a guard rail, not a
  boundary: a user's `config.env` is bash and could redefine prama's own functions, and an agent running
  as you can change your files and its own CLI's settings.
- **The bus log holds no secrets:** keys and tokens are replaced by `***`, and it keeps the newest
  `PRAMA_EVENTS_MAX_KB` (20 MB) plus one older file.
- **A merge waits for the worker's mail:** `worktree merge` refuses while the worker has messages it has
  not received yet (a correction would land after its work did); `--unread-ok` merges anyway.
- **Host policy:** `PRAMA_LAUNCH=0` makes the host context only (prama launches no agents, whatever
  users set), `PRAMA_ALLOW_YOLO=0` refuses yolo everywhere, `PRAMA_PROFILES` lists the provider
  profiles allowed, `PRAMA_TG_SCREENS=0` keeps agent screens off Telegram, and `PRAMA_MERGE_MODE=pr`
  turns merges into pull requests. `prama-agent doctor` shows the policy in force.
- **Roles are guard rails, not a sandbox.** Who may merge, change the plan or manage the fleet is
  decided by the caller: the session of the pane the command runs under (or, for a process detached from
  it, the pane tmux started it in), else `PRAMA_SESSION`. Every
  agent still runs as your user and could edit prama's files. The rules prevent mistakes; to contain a
  hostile agent, run the agents as a separate user, in a container or a VM. See
  [running prama on a shared or production host](HARDENING.md).

Report vulnerabilities as described in [SECURITY.md](../SECURITY.md).

### At work: the work profile

`prama-agent setup --profile work [--zone <name>=<path>]…` configures a work machine in one step, without
questions: only Claude, no yolo, no Remote Control, merges as pull requests, zones only where you name
them, no `.env` copied into worktrees, no Telegram, at most 4 agents. It is one block in your
`config.env`, replaced when applied again. A Claude Code session can do the whole installation for you
by following [AGENT-INSTALL.md](AGENT-INSTALL.md); then you start `prama-agent` from your own terminal.

### Context only: the plugin, the inbox and the map, no agents

Many people work as their own user, with `docker` or `sudo`, and want only what reads their Claude Code
sessions: the plugin, the inbox, the map and the notices, without teams. `prama-agent setup --profile
context` writes that as one block of `config.env` (it replaces the work profile, and the other way round):
`PRAMA_LAUNCH=0`, no yolo, no zone discovery, no copies into worktrees, no watchdog, no Telegram. prama then
refuses to launch an agent or a team, from the command line, the menu or another agent, and `audit` shows
the host as context only. An administrator can fix it for every user with `PRAMA_LAUNCH=0` in
`/etc/prama-agent/config.env`.

### An external audit log

Regulated environments must log every intervention in an external log that can only be appended to.
`PRAMA_AUDIT_SINK` turns it on (it is off by default):

```bash
PRAMA_AUDIT_SINK="file:/var/log/prama/audit.jsonl"   # appended to, one line per event (flock)
PRAMA_AUDIT_SINK="https://logs.example/prama"        # one POST per event (application/json)
```

Each event is one JSON line: `ts`, `event`, `host`, `user` and `prama`, plus the event's own fields:
- `agent_started` and `agent_stopped`: `session`, `by` and `detail`;
- `merge`: `mode` (local or pr), `repo`, `branch`, `base`, `commit`, `worker`, `by`, and `tested` or `pr`;
- `notice_created`, `notice_acknowledged` and `notice_closed`: `notice`, and `from`, `title`, `affects`,
  `contract` or `app`, and `map`.

Values are redacted like the bus log. An event that cannot be delivered waits in
`~/.local/state/prama-agent/audit-sink.spool.jsonl` (0600) and goes first next time, so the log keeps
its order. `audit` warns while events wait there. The URL can carry a token: it never reaches a command
line, and `audit` shows only its host. An administrator can fix the sink for every user in
`/etc/prama-agent/config.env`, where it holds over users' files.

## Telegram (control from your phone)

Optional. Until it is set up nothing of it is loaded or shown, and `prama-agent telegram off`
(`PRAMA_TELEGRAM=0`) turns it off when it is: it stops the bot and leaves its configuration for `telegram on`.

```bash
prama-agent telegram setup     # paste the @BotFather token, then send the one-time code to the bot
prama-agent telegram start     # 24/7 bot in a persistent session (status | logs | restart | stop)
```

One-time pairing code (only your chat and user are authorised), inline menus and argument
whitelists. From the bot you can:

- **Teams** (`/teams`): every team, several per zone, with its agents, state, model and quota; *talk
  to the coordinator* (what you write next goes to it), view its screen, add a worker, or close that
  team (with confirmation). *New team* asks for the zone, the team (an existing one, a suggested name or
  your own) and the workers (`agy × 1-3`, …), then takes your next message as the objective.
- **Alerts** (`/alerts`): agents that need you (blocked by a login, credit or quota, stopped, or past
  90 % of a quota window), each with *view screen*, *restart* and *close*. The watchdog's alerts also
  arrive as messages with *view screen*, *talk* and *restart* buttons, so you act on them in one tap;
  plan alerts and failed acceptance checks come with the team's buttons.
- **Daemons** (`/daemons`): daemon agents with their state and queue; *queue a task* takes your next
  message.
- **Team memory** (team → 🧠 Memory): the team's latest notes; *add a note* takes your next message.
- **Notifications** (`/notify`): choose what the bot sends — everything, important (no bus traffic),
  alerts only, or nothing — and `/mute 1h` (30m, 8h, 24h, off) to receive them without sound.
  Also from the server: `prama-agent telegram alerts important`, `prama-agent telegram mute 8h`.
- **Quota** (`/quota`): 5 h / 7 d / context per agent, flagged at 90 %.
- **Agents**: view a screen, talk, launch, restart or stop; **bug reports** from agents (`/reports`).

Commands work in both languages (`/teams` = `/equipos`, `/alerts` = `/alertas`, `/mute` = `/silencio`…);
the bot's menu and texts follow the interface language.

The bot is a remote terminal: protect your Telegram account with two-step verification.

## Reporting prama-agent bugs (agents included)

Agents use prama all day, so they are the first to notice when it misbehaves. Every role prompt
includes an internal channel for that:

```bash
prama-agent feedback "fleet model agy-backend-2 gemini-4-neon-medium: restarted with the old model"   # agent or you
prama-agent feedback list                  # open reports (also in doctor, the menu and Telegram /reportes)
prama-agent feedback show <id>             # report + context: version, agent, model, state, recent bus events
prama-agent feedback export <id> | gh issue create -R JSNN15/prama-agent -t "…" -F -
prama-agent feedback close <id>
```

Reports stay on the server (`~/.local/state/prama-agent/feedback`, mode `0700`), with provider keys and
token-like strings redacted. A repeated report is counted instead of duplicated, the operator is
notified (bus and Telegram), and **nothing is published without you**: `export` produces the Markdown
for the [bug report template](../.github/ISSUE_TEMPLATE/bug_report.yml), you review it and post it.

## LLM profiles

`--profile` points Claude Code at another Anthropic-compatible endpoint: `openrouter`, `deepseek`,
`glm` or `local` (a router such as claude-code-router). Keys live in `providers.env` (`chmod 600`).

```bash
prama-agent profiles
prama-agent claude backend --profile deepseek
```

## Languages and themes

The whole tool speaks both languages: menu, CLI, the
agents' role prompts (so agents report in your language), the Telegram bot. It follows your locale
(`es_*` → Spanish), or choose with `prama-agent lang en|es|auto`. `prama-agent theme` shows the themes
(midnight, ocean, forest, ember, violet, light for light terminals, mono for high contrast); they paint
the menu, the tmux status bar of every agent and the fzf inspector. Both are also in the menu, under
**⚙ Preferences** (`,`), where moving through the themes previews them live.

## Configuration

`/etc/prama-agent/config.env`, then `~/.config/prama-agent/config.env` (bash syntax, see
[config/config.env.example](../config/config.env.example)).

| Variable | Default | |
| --- | --- | --- |
| `ZONES` / `ZONE_DIRS` | discovered | named working directories |
| `PRAMA_SKIP_PERMISSIONS` | `0` | `1` = YOLO by default |
| `PRAMA_DEFAULT_REMOTE` | `0` | enable the CLIs' remote control by default |
| `PRAMA_FLEET_MAX` / `PRAMA_FLEET_SCOPE` | `8` / `zone` | fleet limits for agents |
| `PRAMA_HOOKS` / `PRAMA_STATUSLINE` | `1` / `1` | health hooks / quota telemetry |
| `PRAMA_QUOTA_WARN` | `90` | quota alert threshold (%) |
| `PRAMA_WATCH_INTERVAL` | `5` | seconds between watchdog passes |
| `PRAMA_WATCH_FULL` | `60` | every how many passes the watchdog looks at every agent, changed or not |
| `PRAMA_WATCHDOG` | `1` | fleet watchdog. It restarts itself if it crashes and comes back when an agent ends a turn, unless you stopped it (`fleet watchdog stop`, until the next launch) |
| `PRAMA_SWARM_WORKERS` | `agy:2` | default workers for `swarm` (`auto`: the coordinator picks; `ask`: it proposes first) |
| `PRAMA_SEND_DELAY` | `0.3` | pause between pasting a message into an agent and pressing Enter (s) |
| `PRAMA_ACCOUNT_BLOCK_TTL` | `3600` | how long `fleet agents` reports an account blocked by a 429 (s) |
| `PRAMA_MENU_KEY` / `PRAMA_NAV_KEY` / `PRAMA_COCKPIT_KEY` / `PRAMA_ASSIST_KEY` | `M-m` / `M-a` / `M-c` / `M-o` | navigation keys inside tmux |
| `PRAMA_WAIT_ALERT` | `120` | seconds a dialog stays open before you get a message |
| `PRAMA_TERMINAL_NOTIFY` / `PRAMA_TERMINAL_NOTIFY_GAP` | `1` / `30` | ring your terminals when something starts needing you / at most once every so many seconds |
| `PRAMA_HUMAN_HOLD` / `PRAMA_ASSIST_HOLD` | `20` / `180` | seconds bus messages wait after you type in an agent / an assistant |
| `PRAMA_ASSIST_OPEN` / `PRAMA_ASSIST_IDLE` | `notify` / `60` | `switch`: take an idle operator (seconds without typing) to a new assistant |
| `PRAMA_ASSIST_PRIVATE` | `1` | `0` lets other agents read an assistant's screen |
| `PRAMA_COMPACT_COLS` | `100` | clients narrower than this get the phone layout |
| `PRAMA_FEEDBACK_MAX_OPEN` | `50` | open bug reports before agents are asked to wait |
| `PRAMA_SWARM_ISOLATE` | `1` | new teams in a git zone: a worktree and branch per executor |
| `PRAMA_WORKTREE_LINK` | — | directories symlinked from the main checkout into each worktree (`node_modules .venv`) |
| `PRAMA_MERGE_TEST` | — | test command every `worktree merge` has to pass before it lands |
| `PRAMA_MERGE_TEST_TIMEOUT` | `1800` | seconds those tests get; past that the merge does not land |
| `PRAMA_LANG` | `auto` | interface language: `en`, `es`, `auto` (from the locale); `prama-agent lang` |
| `PRAMA_THEME` | `midnight` | color theme; `prama-agent theme` lists them |
| `PRAMA_TUI_MOUSE` | `1` | mouse and touch in the menu |
| `PRAMA_TELEGRAM` | `auto` | `0` turns Telegram off, even if it is set up (`prama-agent telegram on\|off`) |
| `PRAMA_TG_NOTIFY` | `all` | Telegram notifications: `all`, `important`, `alerts`, `off` (the bot's `/notify` overrides it) |
| `PRAMA_CLOSED_KEEP` | `30` | ended sessions kept for `prama-agent restore` |
| `PRAMA_MEMORY_MAX_LINES` | `200` | notes kept per team / zone memory |
| `PRAMA_PLAN_STALE_MIN` | `20` | minutes without activity before a task in progress is flagged stale |
| `PRAMA_VERIFY_TIMEOUT` | `1800` | seconds `plan verify` lets a `--check` run |
| `PRAMA_EXPERIMENTAL` | `0` | enable experimental agents (OpenCode) |

**Worktrees** (`-w <branch>`) are created outside the repository
(`<parent>/.prama-worktrees/<repo>/<branch>`), reuse an existing branch without resetting it, and copy
`.env`, `.env.local` and `.mcp.json`.

## Status and roadmap

| Agent | Status |
| --- | --- |
| Claude Code | supported: hooks, quota, resume, presets, remote control |
| Antigravity (`agy`) | supported: hooks, quota, resume, model validation, remote control |
| OpenCode | **experimental**, integrated and tested but off by default (`PRAMA_EXPERIMENTAL=1`) |
| Hermes Agent | **under evaluation**, not integrated |

Running agents on other servers over SSH from the same prama-agent is a planned feature.

OpenCode and Hermes are the two serious candidates for running open-weight models (Qwen, Kimi, GLM,
DeepSeek) through OpenRouter as low-cost workers. The evaluation and the criteria for enabling them
are in [docs/ROADMAP.md](ROADMAP.md).

## Migrating from v5

`prama-agent doctor` detects and cleans up what v5 left behind: it removes the insecure
`/tmp/prama-bus`, `doctor --restore-tmux-conf` restores your original `~/.tmux.conf`, and it lists agents
running outside prama (they do not survive an SSH drop). v5 sessions lived on your personal tmux server;
v6 uses its own.

## Development

```bash
make lint          # bash -n, shellcheck, py_compile
make test          # Telegram bot unit tests + end-to-end suite on an isolated tmux server, HOME and state
make test-matrix   # the CI matrix in local containers: Ubuntu 22.04, Debian 12, Ubuntu 24.04
make screenshots   # docs/img/*.png from a demo fleet (needs chromium)
make demo         # docs/img/demo-*.gif, the README demo (chromium + python3-pil)
```

CI runs the suite in clean containers (tmux 3.2a, 3.3a, 3.4; an unprivileged user with a `/bin/sh`
login shell), plus shellcheck, actionlint, CodeQL and OpenSSF Scorecard. Actions are pinned by commit
SHA and kept current by Dependabot; releases are published from the tag and `CHANGELOG.md`.

Architecture, security invariants and internal API: [docs/ARCHITECTURE.md](ARCHITECTURE.md).
Contributing: [CONTRIBUTING.md](../CONTRIBUTING.md). Changes: [CHANGELOG.md](../CHANGELOG.md).
