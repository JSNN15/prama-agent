# Installing prama-agent with an agent

These are instructions for a coding agent (Claude Code) to install prama-agent for the person it works
for, check what it installs, connect it to their Claude Code sessions and their ecosystem map, and hand
over a report someone can approve. Give the agent this file, or paste:

> Read https://github.com/JSNN15/prama-agent/blob/main/docs/AGENT-INSTALL.md and install prama-agent for me.
> This host is `<name>`, tier `<production|prototype|poc>`. The ecosystem is documented in `<repo or folder>`.

**Spanish:** [AGENT-INSTALL.es.md](AGENT-INSTALL.es.md)

## For the agent: what to do

Run each step, show the person its output, and stop at the first error to say what failed. **Ask before
anything with sudo.** Never pipe a script from the network into a shell. Never open `.env` files or
other secrets.

### 1. Check the requirements

`bash --version` (≥ 4.4), `tmux -V` (≥ 3.2), `git`, `jq`, `flock`, `python3`, and `claude --version`.
`gh` is recommended, for verifying the release. On Debian or Ubuntu, what is missing is
`sudo apt install tmux git jq util-linux python3`. Ask first.

### 2. Download a release and verify it

```bash
tag=$(git ls-remote --tags --refs --sort=-v:refname https://github.com/JSNN15/prama-agent.git 'v*' | sed 's|.*/||' | grep -v -- - | head -n1)
work=$(mktemp -d) && cd "$work"
gh release download "$tag" -R JSNN15/prama-agent -p "prama-agent-$tag.tar.gz" -p SHA256SUMS
sha256sum -c SHA256SUMS                                               # the checksum the release published
gh attestation verify "prama-agent-$tag.tar.gz" -R JSNN15/prama-agent  # built by this repository's release workflow
```

`gh` must be signed in for both commands (`gh auth status`). Without `gh`, or without a sign-in, download both files from `https://github.com/JSNN15/prama-agent/releases/download/$tag/` with
`curl -fsSLO` and run `sha256sum -c SHA256SUMS`. Tell the person that the provenance check was skipped.

### 3. Install it for this user only

If `~/.local/share/prama-agent` already exists, this is an update: use `prama-agent update "$tag"`
there instead of cloning, then run the `diff` below against it.

No sudo: it goes to `~/.local/bin` and `~/.config/prama-agent`. The install is a git clone, so that
`prama-agent update` works later. The verified tarball proves the clone is the same code:

```bash
git clone -q --branch "$tag" --depth 1 https://github.com/JSNN15/prama-agent.git ~/.local/share/prama-agent
tar -xzf "prama-agent-$tag.tar.gz"
diff -r --exclude=.git "prama-agent-$tag" ~/.local/share/prama-agent && echo "clone matches the verified release"
bash ~/.local/share/prama-agent/install.sh
```

### 4. Apply the profile this host needs

- **On a work or shared host:**

  ```bash
  ~/.local/bin/prama-agent setup --profile work [--remote] --zone backend=/path/to/backend
  ```

  It writes one block to `~/.config/prama-agent/config.env`: only Claude, no yolo
  (`PRAMA_ALLOW_YOLO=0`), merges as pull requests, no zone discovery, no `.env` copied into worktrees, no
  Telegram, at most 4 agents. `--remote` keeps Remote Control on for the sessions prama starts; add it
  when the person drives their sessions from claude.ai or the phone. Each zone is a short name for a
  project folder. Point zones at clones, never at folders a running service is served from.
- **When the person wants only the plugin, the inbox and the map, without teams** (for example as their
  own user, with `docker` or `sudo`):

  ```bash
  ~/.local/bin/prama-agent setup --profile context [--remote]
  ```

  prama then launches no agents on this host (`PRAMA_LAUNCH=0`), and `audit` reports it as context only.
- **On the person's own host:** `prama-agent setup` asks instead.

### 5. Connect it to Claude Code

```bash
~/.local/bin/prama-agent plugin install    # from the verified checkout: no network
```

Every Claude Code session the person starts from now on reports its state to `prama-agent inbox`. It also
starts with its place in the ecosystem map, and gets the `prama-onboard`, `prama-survey`,
`prama-ecosystem` and `prama-notify` skills. The plugin only runs `prama-agent`. Removing it is
`prama-agent plugin remove`.

### 6. Bring the host into the ecosystem map

Follow the **prama-onboard** skill. If you cannot load it in this session, read
`~/.local/share/prama-agent/plugins/prama/skills/prama-onboard/SKILL.md`.

1. Find the map. If it already exists in a repository, clone it and run
   `prama-agent eco init <clone>/<folder>`, which only records it. If it does not exist yet, create it
   inside the documentation project the person named.
2. Survey the host with the **prama-survey** skill. Add this host and its applications to the map. Run
   `prama-agent eco check`.
3. Commit the map changes on a branch and open a pull request. Do not push to its default branch.

### 7. Report

```bash
~/.local/bin/prama-agent audit
~/.local/bin/prama-agent doctor
```

Give the person a short report:

- **What was installed:** the release, and whether the checksum and provenance checks passed.
- **The profile** that was applied.
- **The map:** its path and the pull request.
- **The audit:** each warning, with its meaning from [SECURITY-REVIEW.md](SECURITY-REVIEW.md).
- **What could not be done, and why.**

On a production host, suggest `"isolatePeerMachines": true` in `~/.claude/settings.json`: a message from a
session on another machine then waits for their approval.

Do not launch agents from your own session. Claude Code refuses to start inside another Claude Code
session, and the person should own the fleet. Tell them:

> Done. `prama-agent inbox` shows every session and what it needs. `prama-agent` opens the menu.

## For the person: before using it at work

- **Your company's approval comes first:** the AI provider (Claude Code on your company's plan) and
  sending company code to it. prama adds no provider of its own: it starts the `claude` you already use.
  [SECURITY-REVIEW.md](SECURITY-REVIEW.md) is written for whoever approves it.
- **Use your own machine or VM, or a dedicated user.** On a shared server, run it as a user without
  `sudo`, without the `docker` group and without production credentials: an agent can do whatever that
  user can. `prama-agent audit` says which of these apply. See [HARDENING.md](HARDENING.md).
- **Updates are your decision:** `prama-agent update vX.Y.Z` moves to a release you have looked at.
  After an update, run `prama-agent plugin update`.
- **To undo:**
  - `prama-agent plugin remove`;
  - remove the block between `# >>> prama work profile` and `# <<< prama work profile` in
    `~/.config/prama-agent/config.env`;
  - `rm -rf ~/.local/share/prama-agent ~/.local/bin/prama-agent ~/.local/state/prama-agent`.
