# ADR-0007: Claude Code is the platform; prama is the layer across sessions, projects and hosts

Status: Accepted · Date: 2026-12-13

## Context

By late 2026 Claude Code ships much of what prama was built to add: background sessions and a local
agent view (`claude --bg`, `claude agents`), experimental agent teams, Remote Control from the web and
the phone, and messages between sessions on different machines (`ListAgents` / `SendMessage`, carried
over Remote Control, with `crossSessionInbound` and `isolatePeerMachines` to gate them). Plugins bundle
hooks, skills and commands, and they install from a git repository.

What is still missing shows up once one person runs many sessions across an ecosystem of applications
spread over several servers (web apps, databases, synchronisers, cron jobs, messaging services):

1. **Nobody sees all the sessions at once.** The agent view covers one machine. The web and phone lists
   show titles, not which session needs an answer, which has finished, which is waiting on CI, or
   which has died.
2. **Every session starts out knowing nothing about the ecosystem.** The person explains, again, what
   the application is, how to work on it and with whom to coordinate.
3. **A change does not reach the applications that depend on it.** A column, an endpoint, a message
   format or a cron schedule changes in one repository. The consumer lives in another repository,
   often on another server, and it breaks later.
4. **Knowledge about the ecosystem is written in several places and drifts.** A status document,
   README files on each server, and the person's memory all disagree.
5. **A workplace has to approve it, and an agent has to be able to install it.** That means pinned and
   verifiable releases, no new credentials between servers, and a report a security team can read.

The v6.19 plan of agent-to-agent messaging over SSH was dropped (2026-12-13). It would give every agent
on one host keys to the others, so a prompt injection on one server becomes code execution on the
next. It would also have rebuilt transport that Claude Code now provides.

## Decision

prama v7 treats Claude Code as the platform. It adds only what Claude Code lacks, and it adds it in
ways Claude Code can use:

- **A Claude Code plugin (`prama`)**, shipped in this repository and installed from the local
  checkout. Its hooks fire in every session the user runs, including the ones prama did not start:
  - They record the session's state in a private registry.
  - They give the session its place in the ecosystem as context, and a readable title
    (`<app>@<host>`).

  Its skills tell an agent how to onboard a host, survey it, maintain the map, and announce a change.
- **An inbox (`prama-agent inbox`)** that lists every session on this host, and optionally on the
  operator's other hosts, by what it needs from the person:
  - waiting for an answer or a permission;
  - failed;
  - finished and unread;
  - waiting on CI or on a background task;
  - working.

  Each row carries the session's Remote Control link (`CLAUDE_CODE_BRIDGE_SESSION_ID`). Other hosts are
  read over the operator's own SSH: a read-only command, which a forced-command key can restrict to
  exactly that command.
- **An ecosystem map**: one git repository, which can be a folder inside an existing documentation
  project, holding one Markdown file per application, host and change notice, each with flat
  `key: value` front matter. Facts about the ecosystem are written once, there. Project READMEs keep
  their own detail and link to the map rather than copy it. `eco check` reports drift between the
  map and what a host survey finds.
- **A host survey (`prama-agent survey`)** that reads what is on a host without changing anything:
  - repositories, services, timers, cron entries, containers, listening ports, web server sites;
  - the tools installed and the privileges of the user it runs as.

  It never reads secrets: an `.env` file is counted, never opened, and credentials in cron lines and
  remote URLs are redacted.
- **Change notices (`prama-agent notice`)**: a file in the map that names what changed and which
  consumers must act. Each consumer sees it in its session context until it acknowledges it. The
  `prama-notify` skill also tells the consumers' live sessions with `SendMessage`. Git is the record;
  the message is only the nudge.
- **A security posture report (`prama-agent audit`)** and verifiable releases: a tarball, checksums and
  GitHub build provenance, so an installing agent can check what it installs and hand a report to the
  people who approve it.

What prama keeps doing:

- teams on one host (coordinator, executors, worktrees, plan, memory);
- the watchdog;
- the TUI;
- the Telegram bridge;
- `agy` support, unchanged. v7 adds nothing for `agy`: the ecosystem layer is Claude Code only for now.

## Consequences

- prama no longer builds transport between agents. Messages between sessions are Claude Code's, gated
  by Claude Code's own settings, so prama inherits their protections and their limits: plain text,
  best-effort delivery, and a claude.ai sign-in.
- The map is data that ends up in every session's context. Anything that can write to the map can
  write to that context. The map is therefore a reviewed git repository, only short front-matter
  fields and notice titles are injected, each injected block is framed as data rather than
  instructions, and production-tier changes to the map go through pull requests.
- Plugin hooks run in every session of the user. They must stay fast, silent on failure and
  dependency-free. A missing `prama-agent` makes them a no-op.
- The registry is per user and per host. Another host is visible only through the operator's SSH, and
  only to commands the operator runs, not to agents.
