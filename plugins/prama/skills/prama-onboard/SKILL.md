---
name: prama-onboard
description: Set up prama on this host for the person, or bring a host into their ecosystem map. Use when the person asks to install or configure prama, to organise their sessions or servers, to "set everything up", or when prama-agent audit / the session context says the map or plugin is missing.
---

# Onboard a host into prama

You are setting up prama-agent for the person you work for. They will run their Claude Code sessions with it
and approve it at work, so every step must be visible, reversible and explained. Show the output of each
command. Stop at the first error and say what failed. Never use sudo without asking. Never open `.env`
files or other secrets.

## 1. Check what is there

```bash
prama-agent --version || ~/.local/bin/prama-agent --version
prama-agent audit
prama-agent eco path
```

- If prama-agent is missing, follow https://github.com/JSNN15/prama-agent/blob/main/docs/AGENT-INSTALL.md
  (a pinned, verified release, installed for this user only), then come back here.
- Read the audit with the person. Each warning comes with its reason; docs/SECURITY-REVIEW.md explains them.
  A user in `docker`, `sudo` or similar groups lets an agent reach root. Say so plainly, and do not fix it
  yourself. If the person wants only the plugin, the inbox and the map, without teams of agents, propose
  `prama-agent setup --profile context`: prama then launches no agents, and the audit reports those groups as
  the same risk as any Claude Code session of theirs.

## 2. Ask, in one message, only what you cannot find out

- Which host this is, and its tier: production, prototype or proof of concept.
- Where the ecosystem is documented today, for example a documentation project that describes the servers.
  That project should host the map (`prama-agent eco init <that-repo>/ecosystem`). One map for the whole
  ecosystem: if it already exists on another host, clone the same repository here. Do not start a second one.
- Which other hosts the person reaches over SSH, by the aliases in their `~/.ssh/config`. This is for their
  inbox only. Agents never get keys to other hosts.

## 3. Build the map from what is available

1. `prama-agent eco init <folder>` if there is no map, inside the documentation repository when there is one.
2. Run the **prama-survey** skill. It reads this host and adds its applications and host file to the map.
3. Read the existing documentation and move facts into the map's front matter: hosts, paths, what each
   application exposes and consumes, crons, deploy (the real path, CI or not), verify (how a deploy is checked), logs. Link to the documentation instead of copying it.
   Where two documents disagree, list the conflict for the person rather than choosing. If the
   organisation already keeps an inventory (a service manifest, a server list), compare it with
   `prama-agent eco check --against <file>`, and start the map from it with `prama-agent eco import <file>`
   (it adds only what is missing) instead of copying it by hand.
4. `prama-agent eco check`. Fix the errors, and leave the warnings you cannot settle as questions.
5. Commit the map on a branch and open a pull request for the person. Never push to the default branch of
   the map.

## 4. Make the sessions report

```bash
prama-agent plugin status    # prama-agent plugin install, if it is missing
prama-agent inbox
```

- Every Claude Code session the person starts on this host now appears in `prama-agent inbox`. A row
  shows whether the session needs them, has finished, is waiting on CI or is working, with its Remote
  Control link.
- For the other hosts: `prama-agent inbox --host <alias>` works once prama and the plugin are installed
  there too. To keep a host in the inbox for good, add it to `PRAMA_HOSTS` in
  `~/.config/prama-agent/config.env`. A production host can hold that SSH key to the read-only command;
  docs/GUIDE.md, "Other hosts", has the line.

## 5. Hand over, with what is missing

End with a short report:

- what was installed, at which release;
- the map's path and its pull request;
- the audit's remaining warnings;
- the questions from `eco check`;
- what could not be done, and why: no access, a host not reachable, documentation missing.

Suggest `isolatePeerMachines: true` in `~/.claude/settings.json` on production hosts, so a message from a
session on another machine waits for the person's approval.
