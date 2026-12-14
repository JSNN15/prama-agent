# prama-agent: security review

For whoever approves prama-agent on a workplace host. It describes what prama is, what it runs, what it
stores, where it connects, and what it does not protect against. `prama-agent audit --json` produces the
per-host facts this document refers to; attach it to the review.

**Spanish:** [SECURITY-REVIEW.es.md](SECURITY-REVIEW.es.md) · Hardening steps: [HARDENING.md](HARDENING.md) ·
Reporting vulnerabilities: [SECURITY.md](../SECURITY.md)

## What it is

prama-agent organises the person's own Claude Code sessions. It is bash scripts and a Claude Code plugin,
Apache-2.0, with no service of its own and no daemon running as root.

- **No AI provider of its own.** It starts the `claude` CLI the person already uses, on the plan their
  organisation approved, and adds no model, API key or endpoint.
- **No account, telemetry or server of its own.** Nothing is sent to the authors.
- **The same privileges as the person.** It runs as the person's Unix user, and so do the agents it
  starts and the hooks of the plugin.

## What runs

| Piece | When it runs | What it does |
| --- | --- | --- |
| `prama-agent` (bash) | When the person runs it | Starts sessions in a private tmux server (`tmux -L prama`); reads and writes its own state |
| Plugin hooks | At each Claude Code session event: start, prompt, turn end, notification, session end; after `gh pr checks` / `gh run watch`, and after a tool call only when the session was waiting | Record the session's state; at session start, print the ecosystem context and a title |
| Plugin skills | When Claude decides they apply, or the person invokes them | Instructions in Markdown. They run nothing by themselves: whatever Claude does with them goes through Claude Code's normal permissions |
| Watchdog (optional) | While prama's own sessions are running | Reads hook and status files; alerts the person |
| Telegram bridge (optional, off in the work profile) | Only when enabled | Sends summaries, and optionally screen captures, to the person's chat |

Every plugin hook is a fixed command: `plugins/prama/hooks/prama-hook`, which execs `prama-agent`. A hook
never fails the session: a missing `prama-agent`, or an error, results in nothing.

## What it stores

All of it under the person's home folder, in directories created 0700 and files 0600:

| Where | What |
| --- | --- |
| `~/.local/state/prama-agent/` | Session registry; health and quota files; the message log between prama's agents (redacted, rotated at 20 MB); team plans and memory |
| `~/.local/state/prama-agent/sessions/` | For each Claude Code session: its folder, application, state, a one-line extract of the last prompt and of the last answer (secrets redacted), and its Remote Control session id. Removed by the first `inbox` two days after the session ends |
| `~/.config/prama-agent/` | Configuration. Files writable by others are refused |
| `~/.local/state/prama-agent/audit-sink.spool.jsonl` | Only with `PRAMA_AUDIT_SINK`: audit events not delivered yet, sent first next time |
| The ecosystem map | A folder the person chooses, in a git repository: application, host and notice files written by people and agents. **No secrets belong there**, and the survey does not collect them |

prama stores no credentials of its own. Claude Code keeps its sign-in, and SSH and git keep theirs.

## Where it connects

| Connection | When |
| --- | --- |
| None, by default | — |
| `github.com` | Only on `prama-agent update`, or a manual install |
| `api.telegram.org` | Only if the Telegram bridge is enabled |
| SSH to the hosts in `PRAMA_HOSTS` | Only when `prama-agent inbox` runs, by the person or by an agent through `/prama:inbox`, with the person's own SSH configuration and keys. The remote side runs one read-only command, which `authorized_keys` can enforce (`restrict,command=…`) |
| The ecosystem map's git remote | On `prama-agent eco sync` (for example from a cron line) and when someone pushes map changes |
| The audit sink's URL | Only if `PRAMA_AUDIT_SINK` is an `https://` URL: one POST per logged event (agents started and stopped, merges, notices) |

Claude Code's own traffic is Claude Code's: model requests, Remote Control, messages between the person's
sessions. Claude Code's settings and the organisation's managed settings govern it.

## Threat model

prama is a set of **guard rails against mistakes**. It is not a boundary between the person and their
agents: every agent runs as the same Unix user. Isolation between people, and from production, comes from
the operating system and the organisation's Claude Code policy.

| Risk | What prama does | What remains |
| --- | --- | --- |
| An agent acts without confirmation | The host policy (`/etc/prama-agent/config.env`, root-owned, read as data) can forbid yolo, and it wins over user configuration; the work profile sets no yolo | Claude Code's own `defaultMode` and managed settings are what bind sessions prama did not start; `audit` reports the first |
| An agent escalates its own permissions or adds tools | Agents cannot launch agents with more permissions than they have, nor with MCP servers, plugins, extra directories, setting sources or `--bare` | An agent can still run commands as the user: use a user without `sudo`/`docker` (`audit` checks) |
| Prompt injection through the ecosystem map | Only short front-matter fields and notice titles reach a session's context, without control characters, framed as data from the map; production maps change by pull request; `eco import` writes one-line values only, into files the person reviews, and `eco check --against` writes nothing | Anyone who can merge to the map can put text into every session's context: protect its default branch |
| Prompt injection between hosts | prama gives agents no keys to other hosts; when an agent reads the inbox, other hosts' text is removed | Claude Code's messages between sessions on different machines are Claude Code's; `isolatePeerMachines: true` makes each one wait for approval |
| Secrets copied into agents' branches | No file is copied into worktrees by default; `audit` warns when `PRAMA_WORKTREE_COPY_FILES` lists `.env`, keys or `.mcp.json` | A secret an agent writes into its branch is the repository's: review what it commits |
| Secrets leaking into logs, the registry or the survey | Redaction of known key shapes and of the values prama loaded; the survey counts `.env` files without opening them, strips credentials from cron lines and remote URLs, and reads only the source and destination of containers' bind mounts (never their environment) | Redaction is pattern-based: a secret with no recognisable shape can pass |
| Code that changes under the person | Releases are tags with a tarball, `SHA256SUMS` and GitHub build provenance (`gh attestation verify`); `update` moves only to a version the person names; `audit` warns when the installation is not a clean release | — |
| Work reaching production unreviewed | The work profile merges by pull request; the production tier's context tells agents that changes go through a PR with green CI and the deploy pipeline, or through the application's own `deploy:` path followed by its `verify:` step when the map gives them | prama does not control the host's deploy permissions: the organisation's branch protection and CI do |

## Approval checklist

1. The host runs prama under a user without `sudo`, `docker` or similar groups, and without production
   credentials (`audit`: user). Or the host is context only (`setup --profile context`, or `PRAMA_LAUNCH=0`
   in the host policy; `audit`: launch): prama launches no agents, and the user's groups are the same risk
   as any Claude Code session of theirs.
2. Claude Code is the organisation's approved plan. Managed settings, if any, are in place (`audit`:
   claude).
3. The release was verified: the checksum and `gh attestation verify` (AGENT-INSTALL step 2), and `audit`
   shows a release tag with no local changes.
4. A host policy file forbids yolo where required: `PRAMA_ALLOW_YOLO=0` in
   `/etc/prama-agent/config.env`, owned by root.
5. Telegram is off, unless approved (`audit`: telegram). No secrets are copied into worktrees (`audit`:
   worktree files).
6. The ecosystem map is a repository with a protected default branch, and it contains no secrets.
7. On production hosts, `isolatePeerMachines: true` is set in Claude Code (`audit`: peer machines warns
   when the map calls the host production and it is off).

## Removing it

- `prama-agent plugin remove`;
- delete `~/.local/share/prama-agent`, `~/.local/bin/prama-agent`, `~/.local/state/prama-agent` and
  `~/.config/prama-agent`;
- if an administrator installed a host policy, delete `/etc/prama-agent`.

Nothing else is modified, with one exception: agy's hook in `~/.gemini/config/hooks.json`, only if agy
was used (`prama-agent fleet hooks uninstall` removes it).
