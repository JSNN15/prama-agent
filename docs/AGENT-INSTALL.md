# Installing prama-agent with an agent (work profile)

These are instructions for a coding agent (Claude Code) to install and configure prama-agent on a
work machine for the person it works for, who then starts using it from their own terminal. Give the
agent this file, or paste:

> Read https://github.com/JSNN15/prama-agent/blob/main/docs/AGENT-INSTALL.md and install prama-agent
> for me with the work profile. My zones are `<name>=<path>` …

**Spanish:** [AGENT-INSTALL.es.md](AGENT-INSTALL.es.md)

## For the agent: what to do

Run each step, show the person its output, and stop at the first error to say what failed.

1. **Check the requirements.** `bash --version` (≥ 4.4), `tmux -V` (≥ 3.2), `git`, `jq`, `flock`,
   `python3`. On Debian/Ubuntu what is missing is `sudo apt install tmux git jq util-linux python3`:
   **ask the person before running anything with sudo.** `claude --version` must work (Claude Code is
   the only agent in the work profile).
2. **Install a pinned release, for this user only** (no sudo: `~/.local/bin`, `~/.config/prama-agent`):

   ```bash
   tag=$(git ls-remote --tags --refs --sort=-v:refname https://github.com/JSNN15/prama-agent.git 'v*' | sed 's|.*/||' | grep -v -- - | head -n1)
   git clone --branch "$tag" --depth 1 https://github.com/JSNN15/prama-agent.git ~/.local/share/prama-agent
   bash ~/.local/share/prama-agent/install.sh
   ```

   Tell the person which tag you installed. Do not pipe a script from the network into a shell.
3. **Apply the work profile with the person's zones** (each zone is a short name for a project folder;
   point them at clones, never at folders a running service is served from):

   ```bash
   ~/.local/bin/prama-agent setup --profile work --zone backend=/path/to/backend --zone web=/path/to/web
   ```

   It writes one block to `~/.config/prama-agent/config.env`: only Claude, no yolo (`PRAMA_ALLOW_YOLO=0`),
   no Remote Control, merges as pull requests (`PRAMA_MERGE_MODE=pr`), no zone discovery, no `.env` copied
   into worktrees, no Telegram, at most 4 agents. Then it shows the check of the installation.
4. **Check it:** `~/.local/bin/prama-agent doctor`. Report anything it marks.
5. **Hand over.** Do not launch agents from your own session: Claude Code refuses to start inside
   another Claude Code session, and the person should own the fleet. Tell them:

   > Done. Close this session and run `prama-agent` in your terminal. Inside an agent, `Ctrl+b Space`
   > opens a menu of every action and `Ctrl+b ?` shows the shortcuts.

## For the person: before using it at work

- **Your company's approval comes first:** the AI provider (Claude Code on your company's plan), and
  sending company code to it. prama adds no provider of its own; it starts the `claude` you already use.
- **Use your own machine or VM, or a dedicated user.** On a shared server, run it as a user without
  `sudo`, without the `docker` group and without production credentials: an agent can do whatever that
  user can. See [HARDENING.md](HARDENING.md).
- **Updates are your decision:** `prama-agent update vX.Y.Z` moves to a release you have looked at.
- To undo the profile, remove the block between `# >>> prama work profile` and `# <<< prama work profile`
  in `~/.config/prama-agent/config.env`.
