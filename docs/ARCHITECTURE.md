# prama-agent architecture (v7)

Internal design reference for contributors (English only). User documentation:
[README.md](../README.md) · [README.es.md](../README.es.md).

## Module ownership

| File | Responsibility |
| --- | --- |
| `bin/prama-agent` | Entrypoint: pre-dispatch, `prama_init`, subcommand dispatch, launch pipeline |
| `lib/core.sh` | Config loading, private state dirs, **dedicated tmux server**, session state, task queues, event log, process telemetry. No UI. |
| `lib/i18n.sh` | Interface language: `_t` / `_tv` (English msgid → catalog `lib/lang/<lang>/*.sh`), `i18n_init` |
| `lib/ui.sh` | Color themes (`PRAMA_THEMES`, `TH_*` hex for tmux/fzf), display-width aware box engine, widgets |
| `lib/agents.sh` | Per-agent CLI flag builders, provider profiles, git worktrees |
| `lib/roles.sh` | Role prompts, in-pane supervisor (`internal_runner`), daemon loop |
| `lib/bus.sh` | `prama-agent bus …`: assign, report, broadcast, queues, events |
| `lib/swarm.sh` | Teams (`swarm`), the dynamic team cockpit, in-tmux navigation (`--internal-nav`) |
| `lib/health.sh` | CLI hooks (claude, agy) → health file, status line → quota file, `BLOCKED`/quota alerts, fleet watchdog, queued delivery, what needs the operator (`@prama_attention*` tmux options) |
| `lib/fleet.sh` | `prama-agent fleet …`: spawn/kill/model/edit/restart with guard rails |
| `lib/feedback.sh` | `prama-agent feedback …`: bug reports from agents and the operator (local, redacted, deduplicated) |
| `lib/worktrees.sh` | Isolated teams: worker branches (`prama/<team>/<name>`), `worktree status/merge/sync/clean` |
| `lib/plan.sh` | `prama-agent plan …`: team plans (tasks, revisions, history), board, timeline, HTML, honesty checks |
| `lib/memory.sh` | `prama-agent memory …`: shared team / zone notes (`$PRAMA_STATE_HOME/memory`) |
| `lib/prefs.sh` | `lang` and `theme`: apply, save (`_config_set`) and reload the tmux config |
| `lib/setup.sh` | First steps: `setup` wizard, `login` (agent sign-in status), `zones add/remove/scan` (`zones.conf`) |
| `lib/telegram.sh` + `lib/telegram_bot.py` | Telegram bridge |
| `lib/tui.sh` | Interactive full-screen TUI |
| `lib/sessions.sh` | Registry of every Claude Code session of the user (fed by the `prama` plugin's hooks), `inbox` (local and other hosts over the operator's SSH), `plugin install/remove/status` |
| `lib/eco.sh` | The ecosystem map (`PRAMA_ECOSYSTEM`): front-matter parsing, application of a folder, consumers, session context, `eco …`, change notices (`notice …`) |
| `lib/survey.sh` | `survey`: read-only host inventory (repositories, services, timers, cron, containers, ports, web sites, privileges), redacted |
| `lib/audit.sh` | `audit`: the installation's security posture (docs/SECURITY-REVIEW.md) |
| `plugins/prama/` | The Claude Code plugin: `hooks/hooks.json` + `hooks/prama-hook` (execs `--internal-plugin-hook`), skills, `/prama:inbox`; `.claude-plugin/marketplace.json` at the repository root |

Source order: `core.sh` → `ui.sh` → `agents.sh` → `roles.sh` → `bus.sh` → `swarm.sh` → `worktrees.sh` → `plan.sh` → `health.sh`
(`core.sh` sources `i18n.sh`). `fleet.sh`, `feedback.sh`, `memory.sh`, `setup.sh`, `prefs.sh` and `tui.sh` are read the first time
one of their functions is called (`_prama_lazy` in the entrypoint, listing the functions other modules call): what a process has
loaded makes each of its forks slower, and a stub's first call must not depend on globals set at source time unless they use
`declare -g`. `telegram.sh` loads after `prama_init` only if `telegram_enabled`; otherwise `subcmd_telegram` loads it on demand.
`sessions.sh`, `eco.sh`, `survey.sh` and `audit.sh` are lazy too. `--internal-plugin-hook` (the plugin's hooks, in every Claude Code
session of the user) sources only `core.sh`, `health.sh`, `sessions.sh` and `eco.sh`, and prints only the JSON Claude Code reads back;
the plugin's wrapper answers "after a tool call" itself, in bash, unless the session was waiting.
`--internal-hook` and `--internal-statusline` are the fast paths: they source only `core.sh` + `health.sh`; outside prama panes the
hook exits before sourcing anything (agy's hooks are global), and the status line reuses its last output for `PRAMA_SL_MIN` seconds
using bash builtins only (agy redraws it several times per second).
Sourcing has **no side effects**; the entrypoint calls `prama_init` (loads config, discovers zones,
creates private dirs).

## Security invariants

1. **Never `source`/`eval` data.** Session state is `KEY=value` lines read with `state_get`.
2. **All mutable state lives in `$PRAMA_STATE_HOME`** (`~/.local/state/prama-agent`, mode 0700,
   owner-checked by `ensure_private_dir`). Nothing in `/tmp`.
3. **All tmux calls go through `tmx`** (`tmux -L $PRAMA_TMUX_SOCKET -f $PRAMA_TMUX_CONF`). prama never
   touches the user's own tmux server or `~/.tmux.conf`.
4. **Exact tmux targets only:** `-t "=$session"` (session) or `-t "=$session:"` (its active pane).
   Prefer the helpers `tmx_has`, `tmx_kill`, `tmx_send`, `tmx_capture`.
5. **Session names** must match `SESSION_NAME_RE` (`valid_session_name`); build them with
   `session_name_for` / `slugify`.
6. **Secrets never on argv** (visible in `ps`). Pass via env inside the runner or via stdin/config files.
7. **Permissions default to `ask`.** YOLO is opt-in (`--yolo` or `PRAMA_SKIP_PERMISSIONS=1`), and the
   host can forbid it (`PRAMA_ALLOW_YOLO=0`, checked in `launch_agent`, the direct launch, `fleet edit`
   and again by the runner on every restart). `IS_SANDBOX=1` is exported only for yolo as root. A
   context-only host (`PRAMA_LAUNCH=0`, from the user's config or the host policy, `launch_allowed`)
   launches nothing: checked in `launch_agent`, the direct launch and `swarm`.
8. Functions that can fail inside `$(...)` must be followed by `|| exit 1` / `|| return 1` — `die`
   only exits the subshell.
9. **Never type into an agent that is not READY/WORKING, nor over the operator** (`bus_can_inject`:
   it holds messages while a human typed in the session lately, `bus_operator_engaged`; a session showing
   a dialog only a person can answer is WAITING, and an agent can never type there, because Enter would
   answer it (`screen_dialog`; `send --force` is the operator's alone); it reads the pane's
   command: a supervisor dropped to a plain shell is SHELL); BLOCKED agents get a queue. `tmx_send`
   types text only (control characters become spaces) and queued text carries its real sender.
   Because a wrong BLOCKED stops an agent's queue, screen detection is conservative: typed messages are
   skipped whole (CLIs wrap them without a marker), and with healthy hooks only pre-hook dialogs
   (login, trust, model) count.
10. **Hooks never fail or print** (`--internal-hook` always exits 0, stdout/stderr discarded; for agy it
    prints exactly `{}`, the "no decision" answer). prama never edits a user file it cannot parse, and
    only owns the `prama-agent` key of `~/.gemini/config/hooks.json`.
11. **Agents managing agents** go through `_fleet_authorize`: not itself, not a coordinator, within
    `PRAMA_FLEET_SCOPE`; `spawn` is capped by `PRAMA_FLEET_MAX`. The caller is resolved once per command
    by `prama_resolve_caller`: the session whose pane the process descends from wins over
    `PRAMA_SESSION` (a mismatch is logged as an `identity` event). The top-level commands an agent can
    run (`stop`, `restart`, `send`, a direct launch) apply the same rules; `stop --all` is the
    operator's. Guard rails, not a boundary: agents share the operator's Unix user (docs/HARDENING.md).
12. **Pane commands are bash.** They are built with `printf %q` (which may emit `$'…'`), so prama's
    tmux server runs commands with bash (`default-shell`) and only plain panes open the user's login
    shell (`default-command`). Never assume the user's shell can parse a generated command line.
13. **Agents never publish.** The feedback channel writes local reports only; turning one into a
    GitHub issue is an explicit operator step (`feedback export`). Agents cannot close reports.
14. **Teams do not leak into each other.** Routing is by team, never "the most recent coordinator":
    reports and alerts go to `session_team` (the reporter's coordinator; a coordinator's own go to the
    operator), role targets only reach the sender's own team (an agent outside teams: its zone's other
    agents outside teams), and `_fleet_authorize` refuses another team's agents. Per-launch variables
    (`PRAMA_TEAM`…) never reach the tmux server's global environment (`set-environment -gu` in the
    generated tmux.conf), and an agent a coordinator launches takes its team from that coordinator.
15. **prama never handles agent credentials.** `login` asks each CLI (`claude auth status`, agy's token
    file) and opens the CLI's own sign-in; `zones.conf` and every other prama file is data.
16. **Translations are data and never change behaviour.** Catalogs only add `I18N[msgid]=text`; machine
    contracts stay untranslated: `--json` / `--porcelain` output, events, state and health keys, the
    `[PRAMA-SWARM ROLE: … ]` marker, callback data. Screen parsers accept both languages' bus tags.
    Strings are translated when used, never at source time (the language is known after config.env).
17. **Memory is data, scoped like teams.** Notes are single redacted lines in private files, never
    sourced; an agent writes only to its own team's (or zone's) memory and cannot clear one.
18. **The base branch only receives what passed.** `worktree merge` runs one at a time per repository
    (a lock in its git directory), needs a clean base checkout and aborts on conflict. With `--test` the
    merge is made and tried in the repository's integration worktree, and the base moves by fast-forward
    only after it passes: tests never run in the base's checkout, which is the folder live services may
    mount. Only the team's coordinator or the operator merges. Cleaning never deletes unmerged or
    uncommitted work.
19. **The plan is append-only history plus a snapshot.** `tasks` is rewritten under `flock`, `log`
    only grows, revisions only increase; what an agent claims (status, progress) is shown next to what
    is observed (activity, evidence), never instead of it.
20. **Checks are observations prama makes itself.** `plan verify` runs the task's `accept` command in the
    owner's worktree (or the zone's checkout) and records `time:rc:commit` in `checked`; a failure
    reopens a task marked done. This is the one place a command stored in state is executed: it was
    written by the coordinator (same user), it is printed first, and an operator at a terminal
    confirms it (`--yes` skips). A pass on a tree with uncommitted changes is recorded as `<commit>+dirty`
    and is never *checked*. Hand-written evidence stays a claim and is never promoted to *checked*.
21. **Permissions never grow from agent to agent.** `_launch_check_caller` refuses a launch with more
    permissions than the calling agent's (`perm_rank`: plan < ask < yolo) and permission flags in the
    pass-through arguments; a yolo *default* is lowered instead (`perm_cap_default`). `fleet edit --perm`
    applies the same ceiling. Provider profiles outside `PRAMA_PROFILES` are refused in
    `apply_provider_profile`, which every launch and restart goes through.

22. **Assistants are the operator's.** prama never moves the operator's screen by itself (unless
    `PRAMA_ASSIST_OPEN=switch` and the operator is idle), and other agents cannot read an assistant's
    screen (`_assistant_private`). Its brief lives in `<session>.brief`, never in the state file.

23. **What comes back is checked like any input.** `closed/<session>/` is data (read key by key, never
    sourced), kept private. `restore` validates the agent, role, names and conversation id it reads,
    goes through `launch_agent` (host policy, permission ceiling) and refuses a conversation another
    process still uses or a folder that changed. Closing marks the session first (`session_archive
    <s> closed` inside `tmx_kill`), so only what ended with no mark is reported as vanished.

24. **Nothing an agent wrote reaches the operator's terminal raw.** `terminal_notify` writes to the
    terminal itself, past tmux's filtering, so it takes only fixed text and session names, strips control
    characters and cannot block its caller (`timeout`).

25. **Evidence answers what was asked, about the work that was there.** `--accept` is text and never runs; `plan
    verify` runs `--check`, whole. A result (command, merge gate, someone's reading, the operator's word) is
    stored with its commit and kind; changing the task clears it, and a later commit on the owner's branch or to
    the task's files shows it as outdated. A task's owner cannot accept its own work.

26. **The map is data that reaches every session's context.** `eco_context` prints only front-matter fields (capped,
    control characters removed) and notice titles, under a line saying it is data from the map and not the person's
    instructions; notice bodies are only shown on request (`notice show`). Map files are parsed by awk, never sourced.
27. **Other hosts are read, never driven, and only with the operator's SSH.** `inbox --host` runs one fixed read-only
    command (`prama-agent inbox --json --local`), which a forced-command key can enforce; prama stores no keys and gives
    agents none. When the caller is an agent (`CLAUDECODE` or `PRAMA_SESSION`), rows from other hosts lose their
    free text (`msg`, `prompt`, `detail`).
28. **Plugin hooks never disturb a session.** They exit 0 whatever happens, print nothing but Claude Code's JSON, keep
    no secrets (`_oneline` redacts), validate the session id before using it as a file name, and do nothing without
    `prama-agent`.
29. **The survey reads, counts and redacts.** It changes nothing, never runs sudo, never opens `.env` files (it counts
    them), strips credentials from git remotes and cron lines, and gives each probe a time limit.

**The watchdog's cost.** `watchdog_tick` makes one `list-sessions` call per pass and skips a session when `_watch_quiet` says nothing
it can be judged by changed since the last pass (window activity, pane state, mtime of its state/health/quota files, its queue), and
it was READY or WORKING. Anything that can change with the clock or another session (BLOCKED, WAITING, STANDBY, a queue) always gets a
full look, and everyone does every `PRAMA_WATCH_FULL` passes. A new check that depends on time must not assume it runs every pass.

## core.sh API

| Function | Purpose |
| --- | --- |
| `prama_init` | Load config, discover zones, create private dirs, filter `AGENTS` (`SUPPORTED_AGENTS`, plus `EXPERIMENTAL_AGENTS` with `PRAMA_EXPERIMENTAL=1`) |
| `zone_dir <zone>` | Print directory, return 1 if unknown |
| `valid_session_name <s>` / `slugify <s>` / `session_name_for <agent> <zone> <role> [wt]` | Session naming |
| `tmx …` | tmux on the prama server |
| `tmx_running` / `tmx_has <s>` | Server / session checks |
| `tmx_kill <s>` | TERM (then KILL after 5 s) to every pane's process group, then `kill-session`: agents that ignore SIGHUP never outlive their session |
| `tmx_send <s> <text>` | Type literal text + Enter |
| `tmx_capture <s> [lines] [ansi]` | Last N lines of the active pane |
| `tmx_attach <s> [exec_mode]` | Attach/switch/nested-attach correctly from anywhere |
| `prama_sessions [include_internal]` | Session names (telegram bot / cockpits skipped by default) |
| `is_internal_session <s>` | Bot, watchdog or cockpit |
| `terminal_notify <text> [session]` | Bell and OSC 9 on the operator's terminals, except one already on `<session>`; 0 when one was told (invariant 24) |
| `prama_team_order` | `session\|depth\|zone` lines: per zone, each coordinator followed by its agents (`PARENT`) |
| `ensure_tmux_conf [force]` | Write `$PRAMA_TMUX_CONF` and reload |
| `state_write <s> KEY=V…` / `state_get <s> KEY [def]` / `state_remove <s>` / `state_gc` | Session metadata |
| `session_role <s>` | Role from state, else inferred from canonical name |
| `queue_push <target> <text>` / `queue_pop <target>` / `queue_len <target>` / `queue_clear` | Maildir task queues, multi-consumer safe, multiline safe |
| `bus_event <event> <from> <to> <text> [rc]` | Append JSON line to `$PRAMA_BUS_DIR/events.jsonl` (`started`/`stopped` also go to the audit sink) |
| `audit_sink <event> [key value]…` | One JSON line to `PRAMA_AUDIT_SINK` (`file:` or `https://`), redacted; spooled in order when it cannot be delivered; never fails the caller |
| `json_escape <s>` | Full JSON string escaping |
| `snapshot_procs` / `resolve_pane_agent_pid <pid>` / `get_proc_metrics <pid>` | `cpu\|MB\|etime\|comm` |
| `get_host_telemetry` | `load1\|ram_pct\|ram_used_mb` |
| `detect_session_state <s> [dead] [cmd]` | `DEAD BOT STANDBY DAEMON BLOCKED WAITING WORKING SHELL READY` |
| `session_block_info <s> [snippet]` / `screen_block_reason <text>` | `reason\|detail` of a BLOCKED agent (hooks first, screen fallback) |
| `state_set <s> KEY=V…` | Merge keys into the state file (atomic, flock) |
| `health_set` / `health_get` / `health_file` | Hook-reported health: `HEALTH REASON DETAIL ACTIVITY MODEL AGENT_SID TS` |
| `state_args_file <s>` | Pass-through agent args (NUL separated, never evaluated) |
| `quota_get <s> KEY` / `quota_file` | Status line telemetry: `Q_5H Q_7D` (used %), `Q_5H_RESET Q_7D_RESET` (epoch), `CTX COST Q_MODEL Q_PLAN Q_TS` |
| `find_unmanaged_agents` | Agents running outside the prama server |
| `die` / `ok` / `warn` / `info_msg` / `is_in` | Logging / helpers |

Event schema (`events.jsonl`): `{"ts","event","from","to","text","rc"?}`; events: `assign`, `queued`,
`report`, `broadcast`, `started`, `completed`, `stopped`, `blocked`, `recovered`, `quota`, `model`,
`edited`, `restarted`.

Session spec (state file): `ROLE AGENT ZONE PROFILE PERM REMOTE MODEL EFFORT PRESET WORKTREE SESSION_ID
PARENT TARGET_DIR STARTED_AT` (+ `RESTART_REQ` while an in-place restart is pending).

## ui.sh API (stable signatures)

`box_top <title> [right] [color]`, `box_row <color> <content>`, `box_sep [color]`,
`box_bottom [hint] [color]`, `str_width`, `truncate_cols`, `strip_ansi`, `repeat_char`,
`draw_gauge <pct> [width]`, `state_badge <STATE>`, `host_stats_label`, `refresh_dimensions`
(sets `COLS ROWS W IS_COMPACT`), theme vars `C_*`, `IS_TTY`.

Also: `IS_TERM` (stdout is a terminal, regardless of color), `HAS_COLOR`, `gradient_text`, `state_color`,
and variable-returning variants used by the TUI hot path.

## tui.sh API

| Function | Contract |
| --- | --- |
| `tui_main` | Full-screen hub. Returns 1 (prints a plain list) without a terminal; 0 on quit. Reads/updates `AGENT ZONE ROLE PERM_MODE REMOTE PROFILE WORKTREE BG`. |
| `tui_select_box <step> <title> <labels> <metas> <avail> <targets>` | Array *names*. Sets `CHOICE`; returns 0 selected, 2 back (`CHOICE=-1`). Works inside the TUI, standalone, or as a numbered prompt without a TTY. |
| `tui_prompt <label> <var> [default]` | Line-edit popup; 0 only for non-empty input. |
| `tui_confirm <question> [danger] [yes_label]` | 0 on s/S/y/Y. |
| `tui_alert <title> <text> [err\|ok\|info]` / `tui_toast <ok\|err\|info> <text>` | Modal / transient footer message. |

The TUI reads core's process tables (`PS_COMM`, `PS_CHILDREN`, `PS_CPU`, `PS_RSS`, `PS_ETIME`) and
`AGENT_COMM_RE` directly for speed — keep those names stable.

## agents.sh / roles.sh / bus.sh key entry points

- `launch_agent <agent> <zone> <role> <perm> <remote> <profile> <worktree> <mode> [name]` — the single launch
  pipeline; `mode` ∈ `attach | return | bg | porcelain`. Returns non-zero with a stderr message on failure.
- `internal_runner <session> <dir> <profile> <oneshot> <role> <interval> <perm> -- <CMD…>` — pane supervisor.
  When `RESTART_REQ=1`, it rebuilds the command with `compose_session_cmd` (spec + `--resume <id>`) and
  relaunches in the same pane. It waits for the agent with `wait` (`_runner_run`), because bash runs a
  trap only after a foreground command ends and a lost terminal signals only the pane's leader: on
  HUP/TERM `_runner_hangup` ends the agent (TERM to the pane's group, KILL after 5 s), so an agent never
  outlives its pane, whoever closed it. Ctrl+C belongs to the agent while it runs.
- `build_agent_command` reads `AGENT_MODEL AGENT_EFFORT AGENT_SID AGENT_RESUME AGENT_ROLE PRESET` (a claude
  reader gets `--disallowedTools=ExitPlanMode`: its plan mode is a guard, not a step);
  `agent_runtime_env` exports per-agent env inside the pane (opencode: `OPENCODE_CONFIG_CONTENT`, API keys).
- `preset_load` / `preset_find` / `preset_names` / `preset_apply_defaults` — presets (`KEY=value`, never sourced).
- `subcmd_bus`, `subcmd_swarm`, `subcmd_cockpit` / `cockpit_ensure <zone> [focus]`, `nav_main`, `subcmd_telegram`.
- A team is not a separate object: a coordinator plus the sessions whose `PARENT` is it, named by
  `TEAM` (unique in the zone; coordinators without it are the zone's `principal` team). Helpers in
  `core.sh`: `team_name`, `team_label`, `session_team`, `zone_teams`, `find_team`. `launch_agent`
  records `TEAM` from `PRAMA_TEAM` (coordinators) or from the launching coordinator (members);
  `PRAMA_PARENT` overrides the parent. Cockpits are per team (`prama-cockpit-<zone>[-<team>]`).
- Cockpit panes are nested tmux clients attached to the real agent sessions (viewers only): rebuilding
  the cockpit never touches an agent. Key bindings call back with `--internal-nav` and receive the
  socket and state dir explicitly, because tmux does not pass the client's environment to them.
- **Compact layout (phones).** `client-attached`, `client-resized` and `client-session-changed` hooks
  call `--internal-nav fit` for cockpit sessions. Inside a hook `#{client_name}` can name another
  client (the cockpit's nested viewers resize too), so the hook passes `#{hook_client}` (tmux ≥ 3.3)
  and `_nav_fit` re-reads that client's session and width from `list-clients`. Zoom is a toggle and
  hooks fire concurrently, so the test-and-toggle runs as one `if-shell -F` inside the tmux server;
  `@prama_autozoom` marks prama's zoom so a zoom chosen by the operator is never undone. The status bar
  switches its buttons with `#{e|<:#{client_width},PRAMA_COMPACT_COLS}`.

## Machine-readable CLI (used by the Telegram bot and scripts)

`fleet status --json`, `fleet spawn … --json`, `sessions --json`, `zones --json`, `agents --json`,
`feedback list --json`, `teams --json`, `zones --json`, `swarm <zone> --team T --workers A:N --no-open`,
`swarm stop <coordinator>`,
`capture <s> [N]`, `send <s> <text>`,
`<agent> <zone> … --bg --porcelain` (prints only the session name).
