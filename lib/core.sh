#!/usr/bin/env bash
# lib/core.sh — Configuration, private state, dedicated tmux server, bus primitives & process telemetry
# Copyright 2026 Julian Neira Nova
# Licensed under the Apache License, Version 2.0
#
# This module only defines functions and inert defaults. Nothing touches the filesystem or tmux
# until prama_init() is called by the entrypoint. See docs/ARCHITECTURE.md for the public API.

shopt -s extglob

# shellcheck source=lib/i18n.sh
source "${BASH_SOURCE[0]%/*}/i18n.sh"

# ── Defaults (overridable from config.env or the environment) ───────────────
PRAMA_BRAND="${PRAMA_BRAND:-PRAMA AGENT}"
PRAMA_SESSION_PREFIX="${PRAMA_SESSION_PREFIX:-prama}"
PRAMA_WORKTREE_COPY_FILES="${PRAMA_WORKTREE_COPY_FILES:-}"     # files copied into each worktree (none: secrets stay in one place)
PRAMA_LAUNCH="${PRAMA_LAUNCH:-1}"                       # 0 = context only: prama launches no agents (plugin, inbox, map)
PRAMA_SKIP_PERMISSIONS="${PRAMA_SKIP_PERMISSIONS:-0}"   # 0 = ask (safe default), 1 = yolo
PRAMA_DEFAULT_REMOTE="${PRAMA_DEFAULT_REMOTE:-0}"
PRAMA_DEFAULT_ROLE="${PRAMA_DEFAULT_ROLE:-executor}"
PRAMA_DISCOVER_ROOTS="${PRAMA_DISCOVER_ROOTS:-/opt $HOME}"
PRAMA_TMUX_SOCKET="${PRAMA_TMUX_SOCKET:-prama}"         # dedicated tmux server (tmux -L prama)
PRAMA_MENU_KEY="${PRAMA_MENU_KEY:-M-m}"                 # key that detaches back to the menu
PRAMA_NAV_KEY="${PRAMA_NAV_KEY:-M-a}"                   # agent picker popup
PRAMA_COCKPIT_KEY="${PRAMA_COCKPIT_KEY:-M-c}"           # team cockpit ⇄ agent
PRAMA_ASSIST_KEY="${PRAMA_ASSIST_KEY:-M-o}"             # jump to what needs you, next on each press
PRAMA_COMPACT_COLS="${PRAMA_COMPACT_COLS:-100}"         # narrower clients (phones) get the compact layout
# Language and theme from the environment win over config.env (PRAMA_LANG=en prama-agent help).
PRAMA_LANG_ENV=${PRAMA_LANG:-} PRAMA_THEME_ENV=${PRAMA_THEME:-}
PRAMA_LANG="${PRAMA_LANG:-auto}"                        # interface language: en | es | auto (from the locale)
PRAMA_THEME="${PRAMA_THEME:-midnight}"                  # color theme (prama-agent theme lists them)
PRAMA_HOOKS="${PRAMA_HOOKS:-1}"                         # inject state hooks into claude sessions
PRAMA_WATCHDOG="${PRAMA_WATCHDOG:-1}"                   # auto-start the fleet watchdog on launch
PRAMA_WATCH_INTERVAL="${PRAMA_WATCH_INTERVAL:-5}"
PRAMA_FLEET_MAX="${PRAMA_FLEET_MAX:-8}"                 # max live agent sessions (fleet spawn)
PRAMA_FLEET_SCOPE="${PRAMA_FLEET_SCOPE:-zone}"          # what an agent may manage: zone | children | all
PRAMA_OPENCODE_MODEL="${PRAMA_OPENCODE_MODEL:-openrouter/qwen/qwen3-coder:free}"

PRAMA_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}/prama-agent"
PRAMA_STATE_HOME="${PRAMA_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/prama-agent}"
PRAMA_BUS_DIR="${PRAMA_BUS_DIR:-$PRAMA_STATE_HOME/bus}"
PRAMA_TMUX_CONF="${PRAMA_TMUX_CONF:-$PRAMA_STATE_HOME/tmux.conf}"

SUPPORTED_AGENTS=(claude agy)
# Integrated and tested, but not enabled by default (PRAMA_EXPERIMENTAL=1 to opt in). See docs/ROADMAP.md.
EXPERIMENTAL_AGENTS=(opencode)
AGENTS=("${SUPPORTED_AGENTS[@]}")
AGENT_DESCS=(
  "Claude Code (Anthropic / API)"
  "Agy (Antigravity CLI)"
  "OpenCode (OpenRouter · open models)"   # translated where shown (I18N)
)
ZONES=()
ZONE_DIRS=()
ZONE_DESCS=()

PRAMA_SYSTEM_CONFIG_DIR="${PRAMA_SYSTEM_CONFIG_DIR-/etc/prama-agent}"   # set empty to ignore /etc
CONFIG_FILES=("$PRAMA_SYSTEM_CONFIG_DIR/config.env" "$PRAMA_CONFIG_HOME/config.env")
PROVIDER_FILES=("$PRAMA_SYSTEM_CONFIG_DIR/providers.env" "$PRAMA_CONFIG_HOME/providers.env")

# ── Logging (stderr for errors so command substitution stays clean) ─────────
die()      { printf ' %s✖ ERROR:%s %s\n' "${C_ERR:-}" "${C_OFF:-}" "$1" >&2; exit 1; }
ok()       { printf ' %s✔%s %s\n' "${C_LIVE:-}" "${C_OFF:-}" "$1"; }
warn()     { printf ' %s▲%s %s\n' "${C_BRASS:-}" "${C_OFF:-}" "$1" >&2; }
info_msg() { printf ' %s•%s %s\n' "${C_NEON:-}" "${C_OFF:-}" "$1"; }

is_in() {
  local x=$1 e; shift
  for e in "$@"; do [ "$e" = "$x" ] && return 0; done
  return 1
}

# ── Initialization ──────────────────────────────────────────────────────────
# Creates a directory that only the current user can read/write. Refuses symlinks and
# directories owned by someone else (protects against /tmp-style squatting).
ensure_private_dir() {
  local d=$1
  if [ -L "$d" ]; then
    die "$(_t 'Unsafe path (it is a symlink): %s' "$d")"
  fi
  if [ ! -d "$d" ]; then
    (umask 077 && mkdir -p "$d") || die "$(_t 'Could not create %s' "$d")"
  fi
  # A builtin first: this runs for every command and hook.
  if [ ! -O "$d" ]; then
    local owner
    owner=$(stat -c %u "$d" 2>/dev/null || stat -f %u "$d" 2>/dev/null || echo "")
    if [ -n "$owner" ] && [ "$owner" != "$EUID" ]; then
      die "$(_t 'The directory %s belongs to another user (uid %s); refused for safety.' "$d" "$owner")"
    fi
  fi
  chmod 700 "$d" 2>/dev/null || true
}

# The host's config, fixed before any config file runs (a sourced file could change CONFIG_FILES).
[ -v _PRAMA_HOST_CFG ] || declare -gr _PRAMA_HOST_CFG=${PRAMA_SYSTEM_CONFIG_DIR:+$PRAMA_SYSTEM_CONFIG_DIR/config.env}
HOST_ALLOW_YOLO='' HOST_PROFILES='' HOST_LAUNCH='' HOST_AUDIT_SINK='' HOST_AUDIT_SINK_BAD=''

# _cfg_plain <file> <KEY> → the value of the last line that sets KEY, read as data (never run).
# Returns 0 for a plain line (KEY=word, KEY="text", KEY='text', export KEY=…, a trailing comment),
# 1 when nothing sets KEY, 2 when the last line that does is something only bash could work out.
_cfg_plain() {
  local line v='' rc=1
  while IFS= read -r line || [ -n "$line" ]; do
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    [[ "$line" =~ (^|[^A-Za-z0-9_])$2= ]] || continue
    if [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?$2=([A-Za-z0-9_.,:/-]*|\"[^\"\$\`\\]*\"|\'[^\']*\')[[:space:]]*(#.*)?$ ]]; then
      v=${BASH_REMATCH[2]} rc=0
      v=${v#[\"\']} v=${v%[\"\']}
    else
      v='' rc=2
    fi
  done < "$1"
  printf '%s' "$v"
  return $rc
}

# _host_policy <read: 1 the host file was accepted, 0 it was ignored> → HOST_ALLOW_YOLO, HOST_PROFILES, HOST_LAUNCH.
# Read from the file itself, after every config ran: a user's config.env setting variables cannot
# loosen it. Ignored (others could write it, or it cannot be read), the host's policy is the strictest
# one, not none; so is a key the host set in a way prama cannot read as data.
_host_policy() {
  local f=$_PRAMA_HOST_CFG v rc
  HOST_ALLOW_YOLO='' HOST_PROFILES='' HOST_LAUNCH='' HOST_AUDIT_SINK='' HOST_AUDIT_SINK_BAD=''
  [ -n "$f" ] && [ -f "$f" ] || return 0
  if (( ! $1 )); then
    HOST_ALLOW_YOLO=0 HOST_PROFILES=default
    warn "$(_t 'Until %s is fixed, its policy applies at its strictest: no yolo, only the default provider.' "$f")"
    return 0
  fi
  v=$(_cfg_plain "$f" PRAMA_ALLOW_YOLO); rc=$?
  # 0 (or no/false/off) forbids yolo; so does a line prama cannot read.
  if (( rc == 2 )); then
    HOST_ALLOW_YOLO=0
    warn "$(_t '%s sets %s in a way prama cannot read as a plain line: it applies at its strictest.' "$f" PRAMA_ALLOW_YOLO)"
  elif (( rc == 0 )); then
    case ${v,,} in 0|no|false|off) HOST_ALLOW_YOLO=0 ;; esac
  fi
  v=$(_cfg_plain "$f" PRAMA_PROFILES); rc=$?
  if (( rc == 2 )) || { (( rc == 0 )) && [ -n "$v" ] && ! [[ "$v" =~ ^[A-Za-z0-9_\ -]+$ ]]; }; then
    HOST_PROFILES=default
    warn "$(_t '%s sets %s in a way prama cannot read as a plain line: it applies at its strictest.' "$f" PRAMA_PROFILES)"
  elif (( rc == 0 )) && [ -n "$v" ]; then
    HOST_PROFILES=$v
  fi
  # PRAMA_LAUNCH=0 makes the host context only: prama launches no agents there, whatever users set.
  # Only a host file that says so stops launches (an ignored file keeps the yolo and provider limits above).
  v=$(_cfg_plain "$f" PRAMA_LAUNCH); rc=$?
  if (( rc == 2 )); then
    HOST_LAUNCH=0
    warn "$(_t '%s sets %s in a way prama cannot read as a plain line: it applies at its strictest.' "$f" PRAMA_LAUNCH)"
  elif (( rc == 0 )); then
    case ${v,,} in 0|no|false|off) HOST_LAUNCH=0 ;; esac
  fi
  # PRAMA_AUDIT_SINK set by the host: where every intervention is logged, whatever users set. A line prama
  # cannot read is reported by audit (the log would be lost), not guessed at.
  v=$(_cfg_plain "$f" PRAMA_AUDIT_SINK); rc=$?
  if (( rc == 2 )); then
    HOST_AUDIT_SINK_BAD=1
    warn "$(_t '%s sets %s in a way prama cannot read as a plain line: it is not used (prama-agent audit warns).' "$f" PRAMA_AUDIT_SINK)"
  elif (( rc == 0 )) && [ -n "$v" ]; then
    HOST_AUDIT_SINK=$v
  fi
  return 0
}

prama_load_config() {
  local cfg owner grp mode have=() host_ok=0
  # Config files are bash by design (documented): one is read only when it belongs to this user or to
  # root and nobody else can write it, or anyone who could would run code as you. Writable by its group
  # is fine when that group is the user's own (umask 002 gives every file that on Debian/Ubuntu).
  # One stat for all, following links (a config kept in a dotfiles repository).
  for cfg in "${CONFIG_FILES[@]}" "${PROVIDER_FILES[@]}"; do [ -f "$cfg" ] && have+=("$cfg"); done
  local -A ok=()
  if (( ${#have[@]} )); then
    local -a st=(stat -L -c '%u %g %a %n')
    stat -c %u / >/dev/null 2>&1 || st=(stat -L -f '%u %g %Lp %N')   # BSD/macOS
    local sys=${PRAMA_SYSTEM_CONFIG_DIR:+$PRAMA_SYSTEM_CONFIG_DIR/}
    while read -r owner grp mode cfg; do
      [ -n "$cfg" ] || continue
      ! [[ "$owner" =~ ^[0-9]+$ && "$mode" =~ ^[0-7]+$ ]] && continue
      if [ -n "$sys" ] && [[ "$cfg" == "$sys"* ]]; then
        # The host's files speak for the host: root's only, and only root's group may write them. A
        # host file you (or your group) could write would make the host's word yours.
        [ "$owner" = 0 ] || continue
        (( 8#$mode & 8#002 )) && continue
        (( 8#$mode & 8#020 )) && [ "$grp" != 0 ] && continue
      else
        [[ "$owner" == 0 || "$owner" == "$EUID" ]] || continue
        (( 8#$mode & 8#002 )) && continue
        (( 8#$mode & 8#020 )) && [ "$grp" != "${GROUPS[0]:-x}" ] && continue
      fi
      ok[$cfg]=1
    done < <("${st[@]}" "${have[@]}" 2>/dev/null)
    # Whatever stat did not vouch for is not run (unsafe, or an answer prama could not read).
    for cfg in "${have[@]}"; do
      if [ -z "${ok[$cfg]:-}" ]; then
        warn "$(_t 'Ignored %s: it must belong to you or root and be writable only by its owner (chmod go-w).' "$cfg")"
      elif ! [ -r "$cfg" ]; then
        unset 'ok[$cfg]'
        warn "$(_t 'Ignored %s: it cannot be read (chmod a+r, or ask whoever runs this host).' "$cfg")"
      fi
    done
  fi
  [ -n "$_PRAMA_HOST_CFG" ] && [ -n "${ok[$_PRAMA_HOST_CFG]:-}" ] && host_ok=1
  for cfg in "${CONFIG_FILES[@]}" "${PROVIDER_FILES[@]}"; do
    [ -n "${ok[$cfg]:-}" ] || continue
    # shellcheck disable=SC1090
    source "$cfg"
  done
  # The host's word on yolo and providers holds over the user's file.
  _host_policy "$host_ok"
  [ -n "$HOST_ALLOW_YOLO" ] && PRAMA_ALLOW_YOLO=0
  [ -n "$HOST_PROFILES" ] && PRAMA_PROFILES=$HOST_PROFILES
  [ -n "$HOST_LAUNCH" ] && PRAMA_LAUNCH=0
  [ -n "$HOST_AUDIT_SINK" ] && PRAMA_AUDIT_SINK=$HOST_AUDIT_SINK
  # Re-derive paths in case config.env overrode their inputs.
  PRAMA_BUS_DIR="${PRAMA_BUS_DIR:-$PRAMA_STATE_HOME/bus}"
  PRAMA_TMUX_CONF="${PRAMA_TMUX_CONF:-$PRAMA_STATE_HOME/tmux.conf}"
  # Language and theme may come from config.env: reload the catalog and the palette.
  [ -n "$PRAMA_LANG_ENV" ] && PRAMA_LANG=$PRAMA_LANG_ENV
  [ -n "$PRAMA_THEME_ENV" ] && PRAMA_THEME=$PRAMA_THEME_ENV
  i18n_init
  if declare -F ui_init_theme >/dev/null; then ui_init_theme; fi
  if declare -F tui_styles >/dev/null; then tui_styles; fi
}

# zones.conf: zones registered with `prama-agent zones add` (or `setup`), one "name|dir|description"
# line each. It is data, never sourced; zones from config.env come first and win on a name clash.
ZONE_NAME_RE='^[a-z0-9][a-z0-9_-]{0,23}$'
valid_zone_name() { [[ "${1:-}" =~ $ZONE_NAME_RE ]]; }
zones_file() { printf '%s/zones.conf' "$PRAMA_CONFIG_HOME"; }

load_zones_file() {
  local f name dir desc
  f=$(zones_file)
  [ -f "$f" ] || return 0
  while (( ${#ZONE_DESCS[@]} < ${#ZONES[@]} )); do ZONE_DESCS+=(""); done
  while IFS='|' read -r name dir desc; do
    valid_zone_name "$name" && [ -n "$dir" ] || continue
    is_in "$name" "${ZONES[@]}" && continue
    ZONES+=("$name") ZONE_DIRS+=("$dir") ZONE_DESCS+=("${desc:-$dir}")
  done < "$f"
}

# Without any registered zone, every git repository directly under PRAMA_DISCOVER_ROOTS is one
# (ZONES_DISCOVERED=1). Registering a zone turns discovery off: the list is then yours.
ZONES_DISCOVERED=0
discover_zones() {
  [ "${#ZONES[@]}" -gt 0 ] && return 0
  ZONES_DISCOVERED=1
  local root d
  for root in $PRAMA_DISCOVER_ROOTS; do
    [ -d "$root" ] || continue
    for d in "$root"/*; do
      [ -d "$d/.git" ] || continue
      ZONES+=("$(basename "$d")")
      ZONE_DIRS+=("$d")
      ZONE_DESCS+=("git · $(basename "$d")")
    done
  done
  if [ "${#ZONES[@]}" -eq 0 ]; then
    ZONES=("workspace")
    ZONE_DIRS=("$PWD")
    ZONE_DESCS=("directorio actual")
  fi
}

# Call once from the entrypoint after argument pre-dispatch.
prama_init() {
  prama_load_config
  _filter_agents
  # Host policy: with PRAMA_ALLOW_YOLO=0 nothing launches without confirmations, whatever the default.
  [ "${PRAMA_ALLOW_YOLO:-1}" = 0 ] && PRAMA_SKIP_PERMISSIONS=0
  load_zones_file
  discover_zones
  ensure_private_dir "$PRAMA_STATE_HOME"
  ensure_private_dir "$PRAMA_BUS_DIR"
  ensure_private_dir "$PRAMA_BUS_DIR/state"
  ensure_private_dir "$PRAMA_BUS_DIR/inbox"
  : >> "$PRAMA_BUS_DIR/events.jsonl"
  chmod 600 "$PRAMA_BUS_DIR/events.jsonl" 2>/dev/null || true
  export PRAMA_TMUX_SOCKET PRAMA_BUS_DIR PRAMA_STATE_HOME PRAMA_TMUX_CONF
}

# A config.env written for v5 may still list agents prama no longer drives (kimi, gemini, qwen):
# keep only supported ones, in the configured order. Dropped names go to DROPPED_AGENTS (doctor).
_filter_agents() {
  local a d keep=() descs=() allowed=("${SUPPORTED_AGENTS[@]}")
  (( ${PRAMA_EXPERIMENTAL:-0} )) && allowed+=("${EXPERIMENTAL_AGENTS[@]}")
  DROPPED_AGENTS=()
  for a in "${AGENTS[@]}"; do
    if is_in "$a" "${allowed[@]}"; then keep+=("$a"); else DROPPED_AGENTS+=("$a"); fi
  done
  # A legacy list (it named dropped agents): offer every supported agent.
  if (( ${#DROPPED_AGENTS[@]} )); then
    for a in "${SUPPORTED_AGENTS[@]}"; do is_in "$a" ${keep[@]+"${keep[@]}"} || keep+=("$a"); done
  fi
  # Opting in to experimental agents adds them even when AGENTS was left at the default.
  if (( ${PRAMA_EXPERIMENTAL:-0} )); then
    for a in "${EXPERIMENTAL_AGENTS[@]}"; do is_in "$a" ${keep[@]+"${keep[@]}"} || keep+=("$a"); done
  fi
  (( ${#keep[@]} )) || keep=("${SUPPORTED_AGENTS[@]}")
  for a in "${keep[@]}"; do
    case "$a" in
      claude)   d="Claude Code (Anthropic / API)" ;;
      agy)      d="Agy (Antigravity CLI)" ;;
      opencode) d="OpenCode (experimental · OpenRouter)" ;;
    esac
    descs+=("$d")
  done
  AGENTS=("${keep[@]}") AGENT_DESCS=("${descs[@]}")
}

# ── Zones ───────────────────────────────────────────────────────────────────
# Prints the directory of a registered zone; returns 1 if unknown.
zone_dir() {
  local z=$1 i
  for i in "${!ZONES[@]}"; do
    if [ "${ZONES[$i]}" = "$z" ]; then
      printf '%s' "${ZONE_DIRS[$i]}"
      return 0
    fi
  done
  return 1
}

# ── Session names ───────────────────────────────────────────────────────────
# Session names are restricted so they are safe as file names, tmux targets and
# Telegram callback payloads (64 bytes max including an 8-byte action prefix).
SESSION_NAME_RE='^[A-Za-z0-9][A-Za-z0-9_-]{0,47}$'

valid_session_name() { [[ "${1:-}" =~ $SESSION_NAME_RE ]]; }

# slugify: turns arbitrary text into a valid session-name fragment.
# _slug <text> → _S: the same, without a subshell (state paths are built constantly).
_slug() {
  _S=${1//[^A-Za-z0-9_-]/-}
  _S=${_S##+(-)}
  _S=${_S:0:48}
}
slugify() { _slug "$1"; printf '%s' "$_S"; }

# Canonical session name for an agent launch.
session_name_for() {
  local agent=$1 zone=$2 role=$3 wt=${4:-}
  local name="$PRAMA_SESSION_PREFIX"
  [ "$role" != "executor" ] && name+="-$role"
  name+="-$agent-$zone"
  [ -n "$wt" ] && name+="-$wt"
  name=$(slugify "$name")
  printf '%s' "$name"
}

# ── Dedicated tmux server ───────────────────────────────────────────────────
# All prama sessions live on their own server, so the user's personal tmux sessions and
# ~/.tmux.conf are never touched, listed, broadcast to or killed.
tmx() { tmux -L "$PRAMA_TMUX_SOCKET" -f "$PRAMA_TMUX_CONF" "$@"; }

tmx_running() { tmx list-sessions >/dev/null 2>&1; }

# telegram_enabled — the bridge is optional: unless it was set up (and not turned off, PRAMA_TELEGRAM=0)
# nothing of it is loaded or shown.
telegram_enabled() {
  [ "${PRAMA_TELEGRAM:-auto}" != 0 ] || return 1
  [ -f "$PRAMA_CONFIG_HOME/telegram.env" ] || { [ -n "$PRAMA_SYSTEM_CONFIG_DIR" ] && [ -f "$PRAMA_SYSTEM_CONFIG_DIR/telegram.env" ]; }
}

# Exact-match targets: plain "-t name" in tmux does prefix/pattern matching.
tmx_has()  { tmx has-session -t "=$1" 2>/dev/null; }
# tmx_gone <session> → 0 only when tmux answered that it is not there. A call that failed for any
# other reason says nothing about the session, and what follows "gone" is deleting its state.
tmx_gone() {
  local out
  out=$(tmx has-session -t "=$1" 2>&1) && return 1
  [[ "$out" == *"can't find session"* || "$out" == *"session not found"* || "$out" == *"no server running"* \
     || "$out" == *"No such file or directory"* || "$out" == *"Connection refused"* ]]
}
# Closes a session and everything running in it. Killing the tmux session alone only sends
# SIGHUP, which some agent CLIs (agy) ignore once they lose the tty: the agent would survive,
# orphaned, with the supervisor blocked waiting for it. So each pane's process group gets TERM
# first (KILL after 5 s), then the session is removed.
tmx_kill() {
  local s=$1 pid pgids=() g i alive
  tmx_has "$s" || return 1
  session_archive "$s" closed   # deliberate: first, so nothing reads it as a session that vanished
  while IFS= read -r pid; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    g=$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ')
    [[ "$g" =~ ^[0-9]+$ ]] && (( g > 1 )) && pgids+=("$g")
  done < <(tmx list-panes -s -t "=$s" -F '#{pane_pid}' 2>/dev/null)
  for g in ${pgids[@]+"${pgids[@]}"}; do kill -TERM -- "-$g" 2>/dev/null; done
  for (( i = 0; i < 50 && ${#pgids[@]}; i++ )); do
    alive=0
    for g in "${pgids[@]}"; do kill -0 -- "-$g" 2>/dev/null && alive=1; done
    (( alive )) || break
    sleep 0.1
  done
  for g in ${pgids[@]+"${pgids[@]}"}; do kill -KILL -- "-$g" 2>/dev/null; done
  tmx kill-session -t "=$s" 2>/dev/null
  return 0
}

# Pastes text into a session and presses Enter. The text goes in as one paste (bracketed when the
# CLI asked for it; plain keys otherwise) and Enter follows after a short pause: a CLI that is still
# starting up treats a burst of keys plus Enter as a multi-line paste, and the message sits in its
# prompt unsent ("[Pasted text #1 +1 lines]").
tmx_send() {
  local s=$1 text=$2 buf="prama-send-$$-$RANDOM"
  # Control characters would reach the CLI as keystrokes (ESC ends a bracketed paste, ESC [ Z is
  # Shift+Tab — Claude's permission mode —, ^C, CR submits early): text only.
  text=${text//[[:cntrl:]]/ }
  # One sender at a time: another message landing between this text and its Enter would merge with it.
  local lock rc=0; lock="$(state_file "$s").send.lock"
  [ -d "${lock%/*}" ] || lock=/dev/null
  {
    command -v flock >/dev/null 2>&1 && flock 7
    if ! printf '%s' "$text" | tmx load-buffer -b "$buf" -; then rc=1
    elif ! tmx paste-buffer -p -d -b "$buf" -t "=$s:"; then tmx delete-buffer -b "$buf" 2>/dev/null; rc=1
    else
      sleep "${PRAMA_SEND_DELAY:-0.3}"
      tmx send-keys -t "=$s:" Enter || rc=1
    fi
  } 7>>"$lock"
  (( rc == 0 )) || return 1
  # Lets the watchdog submit this message if it still sits in the prompt (never the operator's own).
  [ -f "$(state_file "$s")" ] && state_set "$s" SENT_TS="${EPOCHSECONDS:-$(date +%s)}"
  return 0
}

# True when a session's prompt holds a paste that was never submitted (Claude Code shows it as
# "[Pasted text #N …]" on the input line).
tmx_unsent_paste() {
  tmx_capture "$1" 8 | grep -q '^[❯>] *\[Pasted text #[0-9]'
}

# Prints the last N lines of a session's active pane (ansi=1 keeps colors). "-S -N" alone would
# return N lines of history PLUS the whole visible screen (stale text drives the state detection):
# the capture is cut to the last N lines that are not the blank area below the cursor (trailing
# blanks dropped: tmux 3.2 keeps them on joined lines).
tmx_capture() {
  local s=$1 lines=${2:-40} ansi=${3:-0}
  local flags=(-p -J)
  (( ansi )) && flags+=(-e)
  [[ "$lines" =~ ^[0-9]+$ ]] || lines=40
  tmx capture-pane "${flags[@]}" -t "=$s:" -S "-$lines" 2>/dev/null \
    | awk -v n="$lines" '{ sub(/[ \t]+$/, ""); l[NR] = $0 } /[^[:space:]]/ { last = NR }
        END { if (!last) exit; s = last - n + 1; if (s < 1) s = 1; for (i = s; i <= last; i++) print l[i] }'
}

# session_human_active <session> <since epoch> → 0 when a client attached to the session (directly
# or as a cockpit viewer) has had keyboard or mouse activity since <since>: someone is at it. A
# client's activity starts at its creation time (attaching is not typing; resizes do not count).
session_human_active() {
  local a c since=${2:-0}
  while IFS=' ' read -r a c; do
    [[ "$a" =~ ^[0-9]+$ && "$c" =~ ^[0-9]+$ ]] && (( a > c && a >= since )) && return 0
  done < <(tmx list-clients -t "=$1" -F '#{client_activity} #{client_created}' 2>/dev/null)
  return 1
}

# Lists sessions on the prama server. Internal sessions (telegram bot, watchdog, cockpits) are
# skipped unless include_internal=1 (public API for scripts; no internal caller needs it).
# shellcheck disable=SC2120
prama_sessions() {
  local include_internal=${1:-0} s
  while IFS= read -r s; do
    [ -z "$s" ] && continue
    if (( ! include_internal )) && is_internal_session "$s"; then continue; fi
    printf '%s\n' "$s"
  done < <(tmx list-sessions -F '#{session_name}' 2>/dev/null)
}

# ── Caller identity ─────────────────────────────────────────────────────────
# Agents learn who they are from PRAMA_SESSION, and an environment variable can be unset or
# changed by the agent itself. When this process descends from a pane of prama's tmux server, that
# pane's session is the caller, whatever the environment says (`env -u PRAMA_SESSION` no longer
# turns an agent into the operator). It raises the bar against mistakes and naive bypasses; it is
# not a security boundary: every agent runs as the same Unix user (see SECURITY.md).
prama_resolve_caller() {
  [ -r "/proc/$$/stat" ] || return 0
  local panes pid s stat i
  # Only the pane prama started for the agent counts: a shell the operator opens in another window
  # of that session is still the operator.
  panes=$(tmx list-panes -a -F '#{pane_pid} #{pane_id} #{session_name} #{pane_start_command}' 2>/dev/null) || return 0
  [ -n "$panes" ] || return 0
  local -A owner=() by_pane=()
  local cmd pane
  while read -r pid pane s cmd; do
    [[ "$pid" =~ ^[0-9]+$ ]] && [[ "$cmd" == *--internal-runner* ]] && ! is_internal_session "$s" && owner[$pid]=$s by_pane[$pane]=$s
  done <<< "$panes"
  pid=$$
  local chain=' '
  for (( i = 0; i < 64 && pid > 1; i++ )); do
    chain+="$pid "
    if [ -n "${owner[$pid]:-}" ]; then
      s=${owner[$pid]}
      if [ "${PRAMA_SESSION:-}" != "$s" ]; then
        PRAMA_CALLER_MISMATCH=${PRAMA_SESSION:-<unset>}
        export PRAMA_SESSION=$s
      fi
      return 0
    fi
    IFS= read -r stat < "/proc/$pid/stat" 2>/dev/null || break
    stat=${stat##*) }        # the command name may hold spaces and parentheses
    stat=${stat#* }          # drop the state field: "<ppid> <pgrp> …"
    pid=${stat%% *}
    [[ "$pid" =~ ^[0-9]+$ ]] || break
  done
  # Detached from its pane (setsid, a double fork: the parents end at PID 1), a process still carries the
  # pane tmux started it in. Unsetting that too is possible: these are guard rails (SECURITY.md).
  # Pane ids are per server: the pane counts only if $TMUX names prama's server, not the user's own tmux.
  # A child of the server itself (run-shell: key bindings, menus) is not detached from anything: what
  # TMUX_PANE it has came from the server's environment, not from a pane.
  local srv=''
  if [ -n "${TMUX_PANE:-}" ] && [ -n "${by_pane[$TMUX_PANE]:-}" ] && [ -n "${TMUX:-}" ] \
     && srv=$(tmx display-message -p '#{pid} #{socket_path}' 2>/dev/null) \
     && [ "${TMUX%%,*}" = "${srv#* }" ] && [[ "$chain" != *" ${srv%% *} "* ]]; then
    s=${by_pane[$TMUX_PANE]}
    if [ "${PRAMA_SESSION:-}" != "$s" ]; then
      PRAMA_CALLER_MISMATCH=${PRAMA_SESSION:-<unset>}
      export PRAMA_SESSION=$s
    fi
  fi
  return 0
}

# Permission modes, least to most powerful. An agent never grants more than it has.
perm_rank() { case $1 in plan) echo 0 ;; ask) echo 1 ;; yolo) echo 2 ;; *) echo 1 ;; esac; }

# perm_allowed <mode> → 1 if this host's policy allows it (PRAMA_ALLOW_YOLO=0 forbids yolo).
# Context only (PRAMA_LAUNCH=0, or the host's policy): prama launches no agents; the plugin, inbox and map work.
launch_allowed() { case ${PRAMA_LAUNCH:-1},${HOST_LAUNCH:-} in 0,*|no,*|false,*|off,*|*,0) return 1 ;; esac; return 0; }
perm_allowed() { [ "$1" != yolo ] || { [ "${PRAMA_ALLOW_YOLO:-1}" != 0 ] && [ -z "${HOST_ALLOW_YOLO:-}" ]; }; }

# profile_canonical <name> → the profile's canonical name (aliases: or, zai, router, ccr, native).
profile_canonical() {
  case ${1:-default} in
    ''|default|native) echo default ;; or|openrouter) echo openrouter ;; zai|glm) echo glm ;;
    router|ccr|local) echo local ;; *) echo "$1" ;;
  esac
}

# profile_allowed <name> → 0 if PRAMA_PROFILES (when set) lists it. default is always allowed.
profile_allowed() {
  local p; p=$(profile_canonical "$1")
  [ "$p" = default ] && return 0
  [ -z "${HOST_PROFILES:-}" ] || [[ " $HOST_PROFILES " == *" $p "* ]] || return 1
  [ -z "${PRAMA_PROFILES:-}" ] || [[ " $PRAMA_PROFILES " == *" $p "* ]]
}

# terminal_notify <text> [session] — a bell and an OSC 9 notification (terminals that do not know it
# ignore it) on the terminals the operator has attached, except one already on <session>. Written to
# the terminal itself, which tmux has no command for, so a terminal that stopped reading must not
# hang the caller, and only fixed text and session names may come here (invariant 24).
# Returns 0 when at least one terminal was told.
terminal_notify() {
  (( ${PRAMA_TERMINAL_NOTIFY:-1} )) || return 1
  local text=${1//[[:cntrl:]]/} skip=${2:-} tty term sess rc=1
  while IFS='|' read -r tty term sess; do
    [[ "$term" == tmux* ]] && continue   # the cockpit's viewers
    [ -n "$skip" ] && [ "$sess" = "$skip" ] && continue
    [[ "$tty" == /dev/pts/* || "$tty" == /dev/tty* ]] && [ -c "$tty" ] && [ -w "$tty" ] || continue
    printf '\a\033]9;%s\033\\' "$text" | timeout 2 tee -- "$tty" >/dev/null 2>&1 && rc=0
  done < <(tmx list-clients -F '#{client_tty}|#{client_termname}|#{client_session}' 2>/dev/null)
  return $rc
}

is_internal_session() {
  [[ "$1" == "${PRAMA_SESSION_PREFIX}-telegram-bot" || "$1" == "${PRAMA_SESSION_PREFIX}-watchdog" \
     || "$1" == "${PRAMA_SESSION_PREFIX}-cockpit-"* ]]
}

# Agent sessions grouped as teams, for lists and the cockpit: zone by zone (config order), each
# coordinator followed by the agents it launched (PARENT), then the zone's other agents.
# Prints "session|depth|zone" (depth 1 = member of the coordinator above).
prama_team_order() {
  local s z c
  local -a all=() zorder=()
  local -A zone_of=() parent_of=() role_of=() used=() seenz=()
  mapfile -t all < <(prama_sessions)
  for s in ${all[@]+"${all[@]}"}; do
    zone_of[$s]=$(state_get "$s" ZONE) parent_of[$s]=$(state_get "$s" PARENT) role_of[$s]=$(session_role "$s")
  done
  for z in "${ZONES[@]}"; do zorder+=("$z"); seenz[$z]=1; done
  # A session without a zone (state lost, launched by hand) still gets listed: '-' stands for it,
  # an empty key would abort the whole listing ("bad array subscript").
  for s in ${all[@]+"${all[@]}"}; do
    [ -n "${zone_of[$s]}" ] || zone_of[$s]=-
    z=${zone_of[$s]}
    [ -n "${seenz[$z]:-}" ] || { zorder+=("$z"); seenz[$z]=1; }
  done
  for z in ${zorder[@]+"${zorder[@]}"}; do
    for c in ${all[@]+"${all[@]}"}; do
      [ "${zone_of[$c]}" = "$z" ] && [ "${role_of[$c]}" = coordinator ] || continue
      printf '%s|0|%s\n' "$c" "$z"; used[$c]=1
      for s in ${all[@]+"${all[@]}"}; do
        [ -z "${used[$s]:-}" ] && [ "${parent_of[$s]}" = "$c" ] || continue
        printf '%s|1|%s\n' "$s" "$z"; used[$s]=1
      done
    done
    for s in ${all[@]+"${all[@]}"}; do
      [ -z "${used[$s]:-}" ] && [ "${zone_of[$s]}" = "$z" ] || continue
      printf '%s|0|%s\n' "$s" "$z"; used[$s]=1
    done
  done
}

# ── Teams ───────────────────────────────────────────────────────────────────
# A team is a coordinator plus the sessions it launched (PARENT). A zone can hold several teams,
# each with a name unique in the zone (TEAM on the coordinator and its members). Coordinators from
# before named teams have no TEAM: they are the zone's "principal" team.
TEAM_NAME_RE='^[a-z0-9][a-z0-9-]{0,19}$'
PRAMA_DEFAULT_TEAM="${PRAMA_DEFAULT_TEAM:-principal}"

valid_team_name() { [[ "${1:-}" =~ $TEAM_NAME_RE ]]; }

# team_name <coordinator> → its team name
team_name() { state_get "$1" TEAM "$PRAMA_DEFAULT_TEAM"; }

# team_label <coordinator> → "backend" for the principal team, "backend · seguridad" otherwise
team_label() {
  local t z
  t=$(team_name "$1") z=$(state_get "$1" ZONE)
  if [ "$t" = "$PRAMA_DEFAULT_TEAM" ]; then printf '%s' "$z"; else printf '%s · %s' "$z" "$t"; fi
}

# session_team <session> → coordinator of the session's team (itself for a coordinator)
session_team() {
  local s=$1 p
  [ "$(session_role "$s")" = coordinator ] && { printf '%s' "$s"; return 0; }
  p=$(state_get "$s" PARENT)
  [ -n "$p" ] && [ "$p" != operator ] && valid_session_name "$p" && tmx_has "$p" \
    && [ "$(session_role "$p")" = coordinator ] && { printf '%s' "$p"; return 0; }
  return 1
}

# zone_teams <zone> → coordinators of the zone, one per line
zone_teams() {
  local s
  while IFS= read -r s; do
    [ "$(session_role "$s")" = coordinator ] && [ "$(state_get "$s" ZONE)" = "$1" ] && printf '%s\n' "$s"
  done < <(prama_sessions)
  return 0
}

# find_team <zone> <team> → its coordinator
find_team() {
  local c
  while IFS= read -r c; do
    [ "$(team_name "$c")" = "$2" ] && { printf '%s' "$c"; return 0; }
  done < <(zone_teams "$1")
  return 1
}

# Attaches to a prama session from wherever we are:
#  - inside the prama server  → switch-client
#  - inside another tmux      → nested attach (TMUX unset), returns on detach
#  - plain terminal           → attach -d (detaches stale/zombie clients)
# With exec_mode=1 the current process is replaced (CLI usage).
tmx_attach() {
  local s=$1 exec_mode=${2:-0}
  local cmd
  if [ -n "${TMUX:-}" ] && [[ "${TMUX%%,*}" == */"$PRAMA_TMUX_SOCKET" ]]; then
    cmd=(tmux -L "$PRAMA_TMUX_SOCKET" switch-client -t "=$s")
  elif [ -n "${TMUX:-}" ]; then
    cmd=(env -u TMUX tmux -L "$PRAMA_TMUX_SOCKET" -f "$PRAMA_TMUX_CONF" attach-session -t "=$s")
  else
    cmd=(tmux -L "$PRAMA_TMUX_SOCKET" -f "$PRAMA_TMUX_CONF" attach-session -d -t "=$s")
  fi
  if (( exec_mode )); then exec "${cmd[@]}"; fi
  "${cmd[@]}" || true
}

# tmux_at_least <major> <minor> → 0 when the installed tmux is that version or newer (cached).
tmux_at_least() {
  if [ -z "${TMUX_VER_CACHE:-}" ]; then
    TMUX_VER_CACHE=$(tmux -V 2>/dev/null); TMUX_VER_CACHE=${TMUX_VER_CACHE#tmux }
    [[ "$TMUX_VER_CACHE" =~ ^(next-)?([0-9]+)\.([0-9]+) ]] && TMUX_VER_CACHE="${BASH_REMATCH[2]} ${BASH_REMATCH[3]}" || TMUX_VER_CACHE='0 0'
  fi
  local maj=${TMUX_VER_CACHE% *} min=${TMUX_VER_CACHE#* }
  (( maj > $1 || (maj == $1 && min >= $2) ))
}

# Writes the managed tmux config for the prama server (never ~/.tmux.conf) and reloads it.
TMUX_CONF_VERSION="prama-agent-managed-v6.17.0"
ensure_tmux_conf() {
  local force=${1:-0}
  # The theme and the language are part of the generated file: changing either regenerates it.
  # So are the keys, the compact width and prama's own path (the bindings call it back).
  local style="# style: theme=${UI_THEME:-midnight} lang=${PRAMA_UI_LANG:-en} keys=$PRAMA_MENU_KEY,$PRAMA_NAV_KEY,$PRAMA_COCKPIT_KEY,$PRAMA_ASSIST_KEY,${PRAMA_JUMP_KEYS:-1} cols=${PRAMA_COMPACT_COLS:-100} self=${SELF_PATH:-prama-agent}"
  if (( force )) || [ ! -f "$PRAMA_TMUX_CONF" ] || ! grep -q "$TMUX_CONF_VERSION" "$PRAMA_TMUX_CONF" 2>/dev/null \
     || ! grep -qxF "$style" "$PRAMA_TMUX_CONF" 2>/dev/null \
     || ! grep -q "bind -n $PRAMA_MENU_KEY " "$PRAMA_TMUX_CONF" 2>/dev/null; then
    local tmp="$PRAMA_TMUX_CONF.tmp.$$" nav
    local A=${TH_ACCENT:-#38bdf8} H=${TH_HEAD:-#0f172a} T=${TH_TEXT:-#e2e8f0} B=${TH_BADGE:-#1e293b}
    local BD=${TH_BORDER:-#334155} M=${TH_MUTED:-#64748b} OK=${TH_OK:-#34d399} SEL=${TH_SEL:-#1e3a5f} SF=${TH_SELFG:-#f0f9ff}
    local WARN=${TH_WARN:-#fbbf24}
    local l_agents l_nav k_menu k_nav k_cockpit
    k_menu=${PRAMA_MENU_KEY//M-/Alt+} k_nav=${PRAMA_NAV_KEY//M-/Alt+} k_cockpit=${PRAMA_COCKPIT_KEY//M-/Alt+}
    _tv l_agents 'AGENTS'; _tv l_nav '%s agents · %s cockpit · Ctrl+b ? keys' "$k_nav" "$k_cockpit"
    # Key bindings call back into prama with this server's socket and state (tmux does not
    # pass the client's environment to run-shell / display-popup).
    printf -v nav 'env PRAMA_TMUX_SOCKET=%q PRAMA_STATE_HOME=%q %q --internal-nav' \
      "$PRAMA_TMUX_SOCKET" "$PRAMA_STATE_HOME" "${SELF_PATH:-prama-agent}"
    # Clickable status ranges need tmux ≥ 3.3 (Ubuntu 22.04 ships 3.2a: plain buttons there).
    local left_btns status_left status_right narrow
    local right_full="#[fg=$M]#{session_name} #[fg=$OK]● #[fg=$T]%H:%M "
    status_right=$right_full
    if tmux_at_least 3 3; then
      # Each button names its key: nobody has to remember them.
      left_btns="#[range=user|menu]#[bg=$A,fg=$H,bold] ◂ MENU #[nobold]$k_menu #[norange]#[range=user|agents]#[bg=$B,fg=$T] ☰ $l_agents #[fg=$M]$k_nav #[norange]#[range=user|cockpit]#[bg=$BD,fg=$T] ▦ COCKPIT #[fg=$M]$k_cockpit #[norange]#[range=user|help]#[bg=$B,fg=$T] ? #[norange]#[default] "
      # Phones: wide tap targets, icons only, plus previous / next agent.
      local left_compact="#[range=user|menu]#[bg=$A,fg=$H,bold]  ◂  #[norange]#[range=user|prev]#[bg=$B,fg=$T]  ◀  #[norange]#[range=user|agents]#[bg=$BD,fg=$T]  ☰  #[norange]#[range=user|next]#[bg=$B,fg=$T]  ▶  #[norange]#[range=user|cockpit]#[bg=$BD,fg=$T]  ▦  #[norange]#[default] "
      narrow="#{e|<:#{client_width},${PRAMA_COMPACT_COLS:-100}}"
      left_btns="#{?$narrow,${left_compact//,/#,},${left_btns//,/#,}}"
      status_right="#{?$narrow,#[fg=$T]#{=|12|…:#{s/^${PRAMA_SESSION_PREFIX}-//:session_name}} ,$right_full}"
    else
      left_btns="#[bg=$A,fg=$H,bold] ◂ MENU #[bg=$B,fg=$T] $l_nav #[default] "
      left_btns=${left_btns//,/#,}
    fi
    # Cockpit panes are nested clients of this server: they get a bare status line, the buttons
    # belong to the outer client only. They are told apart by their terminal (published by
    # cockpit_ensure), not by TERM: prama run inside the user's own tmux has TERM tmux* too.
    local viewer="#{m:* #{client_tty} *,#{@prama_viewer_ttys}}"
    status_left="#{?$viewer,,$left_btns}"
    # What only the operator can move, published by the watchdog: "▲ 2 <first>" ("▲2" on a phone).
    # An assistant waiting for them: "★ <name>". A tap or the key jumps to it.
    local assist_btn attn_btn short
    short="#{s/^${PRAMA_SESSION_PREFIX}-//:"
    local attn_wide=" ▲ #{@prama_attention} #{=|14|…:${short}@prama_attention_top}} "
    if tmux_at_least 3 3; then
      attn_btn="#[range=user|attention]#[bg=$WARN#,fg=$H#,bold]#{?$narrow, ▲#{@prama_attention} ,$attn_wide}#[norange]#[default] "
      assist_btn="#[range=user|assist]#[bg=$OK#,fg=$H#,bold] ★ #{=|14|…:${short}@prama_assist}} #[norange]#[default] "
    else
      attn_btn="#[bg=$WARN#,fg=$H#,bold]$attn_wide#[default] "
      assist_btn="#[bg=$OK#,fg=$H#,bold] ★ #{=|14|…:${short}@prama_assist}} #[default] "
    fi
    status_left+="#{?$viewer,,#{?#{@prama_attention},$attn_btn,}#{?#{@prama_assist},$assist_btn,}}"
    # In a hook, #{client_name} can be another client (the cockpit's nested viewers): use the
    # client that fired it (#{hook_client}, tmux ≥ 3.3); fit re-checks its session and width.
    local fit_hooks=''
    if [ -n "${narrow:-}" ]; then
      local fit="if-shell -F '#{m:${PRAMA_SESSION_PREFIX}-cockpit-*,#{session_name}}' { run-shell -b \"$nav fit '#{hook_client}' '#{session_name}'\" }"
      fit_hooks="# Cockpit on a narrow screen: one agent at a time (zoomed pane); back to the split on a wide one.
set-hook -g client-attached { $fit }
set-hook -g client-resized { $fit }
set-hook -g client-session-changed { $fit }"
    fi
    # Pane commands are built with bash quoting (printf %q, \$'…'): tmux must run them with bash,
    # not with the user's login shell (dash, fish… cannot parse them). Plain new panes still
    # open the user's own shell.
    local shells bash_bin user_shell
    bash_bin=$(command -v bash 2>/dev/null || printf '/bin/bash')
    printf -v shells 'set -g default-shell %q' "$bash_bin"
    user_shell=${SHELL:-}
    if [ -n "$user_shell" ] && [ -x "$user_shell" ] && [ "${user_shell##*/}" != bash ]; then
      printf -v user_shell 'exec %q -l' "$user_shell"
      shells+=$'\n'"set -g default-command \"${user_shell//\"/\\\"}\""
    fi
    local jump_keys='' i
    for i in 1 2 3 4 5 6 7 8 9; do
      if [ "${PRAMA_JUMP_KEYS:-1}" != 0 ]; then
        jump_keys+="bind -n M-$i run-shell -b \"$nav jump '#{client_name}' '#{session_name}' $i\""$'\n'
      else
        jump_keys+="unbind -n M-$i"$'\n'   # a running server keeps old bindings on source-file
      fi
    done
    cat > "$tmp" <<EOF
# $TMUX_CONF_VERSION — generated, do not edit (regenerated by 'prama-agent doctor')
$style
# Applies only to the dedicated prama tmux server (tmux -L $PRAMA_TMUX_SOCKET).

$shells
set -g mouse on
set -g history-limit 50000
set -g default-terminal "tmux-256color"
set -ga terminal-overrides ",*256col*:Tc,xterm*:Tc,tmux*:Tc"
set -as terminal-features ",*:sync"
set -s escape-time 10
setw -g aggressive-resize on
set -g set-clipboard on
set -g focus-events on
setw -g mode-keys vi
set -g detach-on-destroy on
set -g base-index 0
set -g renumber-windows on
# Per-launch variables never belong to the server: tmux copies the environment of the process that
# starts it into the global environment, and every later pane would inherit them (wrong team).
set-environment -gu PRAMA_TEAM
set-environment -gu PRAMA_TEAM_ISOLATE
set-environment -gu PRAMA_TEAM_BASE
set-environment -gu PRAMA_PARENT
set-environment -gu PRAMA_SESSION
set-environment -gu TMUX_PANE
set-environment -gu PRAMA_ROLE
set-environment -gu PRAMA_WT_BRANCH
set-environment -gu PRAMA_WT_DIR
set-environment -gu PRAMA_SL_CACHE
set-environment -gu RESTORE_SID
set-environment -gu RESTORE_FOR
set-environment -gu IS_SANDBOX
# A server started from inside a Claude Code session must not pass its identity on: claude refuses to
# start under CLAUDECODE, and the others are that session's own.
set-environment -gu CLAUDECODE
set-environment -gu CLAUDE_PID
set-environment -gu CLAUDE_EFFORT
set-environment -gu CLAUDE_CODE_ENTRYPOINT
set-environment -gu CLAUDE_CODE_EXECPATH
set-environment -gu CLAUDE_CODE_SESSION_ID
set-environment -gu CLAUDE_CODE_CHILD_SESSION
set-environment -gu CLAUDE_CODE_SESSION_ATTENDED
set-environment -gu CLAUDE_CODE_BRIDGE_SESSION_ID
set-environment -gu CLAUDE_CODE_MESSAGING_SOCKET
set-environment -gu CLAUDE_CODE_MESSAGING_TOKEN

# Navigation (works inside agents and the cockpit; the agent keeps running):
#   $PRAMA_MENU_KEY menu · $PRAMA_NAV_KEY agent picker · $PRAMA_COCKPIT_KEY team cockpit ⇄ agent · $PRAMA_ASSIST_KEY what needs you
#   Alt+1…9 agent N · prefix Space: every action in a menu (no Alt needed) · prefix ?: the shortcuts
#   prefix n / p: next / previous agent · prefix z: zoom the focused cockpit pane
bind -n $PRAMA_MENU_KEY detach-client
bind m detach-client
bind Space run-shell -b "$nav menu '#{client_name}' '#{session_name}'"
bind ? run-shell -b "$nav help '#{client_name}'"
$jump_keys
# Right click: prama's menu (tmux's own offers Kill and Respawn, which would lose the agent's
# conversation). An application that asked for the mouse still gets its click.
bind -n MouseDown3Pane if-shell -F '#{mouse_any_flag}' { send-keys -M } { run-shell -b "$nav menu '#{client_name}' '#{session_name}'" }
bind -n MouseDown3Status run-shell -b "$nav menu '#{client_name}' '#{session_name}'"
bind -n MouseDown3StatusLeft run-shell -b "$nav menu '#{client_name}' '#{session_name}'"
unbind -n M-MouseDown3Pane
bind -n MouseDown3StatusRight run-shell -b "$nav menu '#{client_name}' '#{session_name}'"
# (display-popup does not expand #{client_name} in its command: run-shell does, then opens the popup)
bind -n $PRAMA_NAV_KEY run-shell -b "$nav click '#{client_name}' '#{session_name}' agents"
bind -n $PRAMA_COCKPIT_KEY run-shell -b "$nav cockpit '#{client_name}' '#{session_name}'"
bind -n $PRAMA_ASSIST_KEY run-shell -b "$nav attention '#{client_name}' '#{session_name}'"
bind n run-shell -b "$nav next '#{client_name}' '#{session_name}'"
bind p run-shell -b "$nav prev '#{client_name}' '#{session_name}'"
# Status bar buttons (tap in Termius or click): ◂ MENU · ☰ AGENTES · ▦ COCKPIT
# (narrower than $PRAMA_COMPACT_COLS columns: ◂ ◀ ☰ ▶ ▦, with previous / next agent)
bind -n MouseDown1StatusLeft run-shell -b "$nav click '#{client_name}' '#{session_name}' '#{mouse_status_range}'"

$fit_hooks

# Pane titles show the agent role
set -g pane-border-status top
set -g pane-border-lines heavy
set -g pane-border-format " #[bold]#{?pane_active,#[fg=$A],#[fg=$M]}#{pane_title}#[default] "
set -g pane-border-style "fg=$BD"
set -g pane-active-border-style "fg=$A"

# Status bar: left segment is a tappable "back to menu" button (Termius / mouse)
set -g status-interval 5
set -g status-style "bg=$H,fg=$T"
set -g status-left "$status_left"
set -g status-left-length 90
set -g status-right "$status_right"
set -g status-right-length 60
set -g window-status-format ""
set -g window-status-current-format ""
set -g message-style "bg=$B,fg=$T"
set -g mode-style "bg=$SEL,fg=$SF"
EOF
    mv -f "$tmp" "$PRAMA_TMUX_CONF"
    if tmx_running; then tmx source-file "$PRAMA_TMUX_CONF" 2>/dev/null || true; fi
  fi
}

# ── Session state (KEY=value files; never sourced, never eval'd) ────────────
state_file() { _slug "$1"; printf '%s/state/%s.env' "$PRAMA_BUS_DIR" "$_S"; }

# state_write <session> KEY=VALUE...   (atomic replace)
state_write() {
  local s=$1; shift
  local f tmp kv
  f=$(state_file "$s")
  tmp="$f.tmp.$$"
  {
    printf 'SESSION_NAME=%s\n' "$s"
    for kv in "$@"; do
      kv=${kv//$'\n'/ }
      printf '%s\n' "$kv"
    done
  } > "$tmp" && mv -f "$tmp" "$f"
}

# state_get <session> KEY [default]
state_get() {
  local f k v
  _slug "$1"; f="$PRAMA_BUS_DIR/state/$_S.env"
  if [ -f "$f" ]; then
    while IFS='=' read -r k v; do
      [ "$k" = "$2" ] && { printf '%s' "$v"; return 0; }
    done < "$f"
  fi
  printf '%s' "${3:-}"
}

# state_remove <session> [reason] — keeps a copy for `restore` first (see session_archive).
state_remove() {
  local f
  f=$(state_file "$1")
  session_archive "$1" "${2:-}"
  rm -f "$f" "${f%.env}".{args,health,quota,sl,prompt.md,brief} "$f.lock" "$f.send.lock" "${f%.env}.health.lock" "${f%.env}.quota.lock" 2>/dev/null || true
  _slug "$1"; rm -f "$PRAMA_BUS_DIR/digest/$_S" 2>/dev/null || true
}

# state_set <session> KEY=VALUE...   (merge: replaces only the given keys, atomic, serialized)
state_set() { _kv_merge "$(state_file "$1")" "$@"; }

# _kv_merge <file> <session> KEY=VALUE...  — shared by state_set / health_set
_kv_merge() {
  local f=$1 s=$2; shift 2
  local tmp="$f.tmp.$$" kv k line
  declare -A upd=()
  local order=()
  for kv in "$@"; do
    k=${kv%%=*}
    [[ "$k" =~ ^[A-Z_][A-Z0-9_]*$ ]] || continue
    [ -n "${upd[$k]+x}" ] || order+=("$k")
    upd[$k]=${kv//$'\n'/ }
  done
  {
    command -v flock >/dev/null 2>&1 && flock 8
    {
      if [ -f "$f" ]; then
        while IFS= read -r line; do
          k=${line%%=*}
          [ -n "${upd[$k]+x}" ] && continue
          printf '%s\n' "$line"
        done < "$f"
      else
        printf 'SESSION_NAME=%s\n' "$s"
      fi
      for k in "${order[@]}"; do printf '%s\n' "${upd[$k]}"; done
    } > "$tmp" && mv -f "$tmp" "$f"
  } 8>>"$f.lock"
}

# ── Agent health (written by hooks / screen detection, read by watchdog & fleet) ──
# Keys: HEALTH=ok|blocked  REASON  DETAIL  ACTIVITY=working|idle|ended  MODEL  AGENT_SID  TS
health_file() { local f; f=$(state_file "$1"); printf '%s' "${f%.env}.health"; }
health_set()  { _kv_merge "$(health_file "$1")" "$@" "TS=${EPOCHSECONDS:-$(date +%s)}"; }
health_get()  { _slug "$1"; _kv_get "$PRAMA_BUS_DIR/state/$_S.health" "$2" "${3:-}"; }

# Usage telemetry, written by the CLI status line (statusline_ingest in health.sh).
# Keys: Q_5H Q_7D (quota used %, highest bucket)  Q_5H_RESET Q_7D_RESET (epoch)  CTX (context
# used %)  COST (USD)  Q_MODEL  Q_PLAN  Q_TS
quota_file() { _slug "$1"; printf '%s/state/%s.quota' "$PRAMA_BUS_DIR" "$_S"; }
quota_get()  { _slug "$1"; _kv_get "$PRAMA_BUS_DIR/state/$_S.quota" "$2" "${3:-}"; }
# Quota is per account (agent + profile), not per session: the last reading of any session of an
# account is kept here, so a coordinator can see an exhausted account before launching on it.
account_quota_file() { printf '%s/accounts/%s-%s.quota' "$PRAMA_BUS_DIR" "$(slugify "$1")" "$(slugify "${2:-default}")"; }

# _kv_get <file> <KEY> [default]
_kv_get() {
  local k v
  if [ -f "$1" ]; then
    while IFS='=' read -r k v; do
      [ "$k" = "$2" ] && { printf '%s' "$v"; return 0; }
    done < "$1"
  fi
  printf '%s' "${3:-}"
}

# Launch arguments passed through to the agent CLI (NUL separated, never evaluated).
state_args_file() { local f; f=$(state_file "$1"); printf '%s' "${f%.env}.args"; }

# Role of a session: explicit state first, then inferred from the canonical name.
session_role() {
  local s=$1 r
  r=$(state_get "$s" ROLE)
  if [ -z "$r" ]; then
    case "$s" in
      "${PRAMA_SESSION_PREFIX}-coordinator-"*) r=coordinator ;;
      "${PRAMA_SESSION_PREFIX}-reader-"*)      r=reader ;;
      "${PRAMA_SESSION_PREFIX}-daemon-"*)      r=daemon ;;
      *)                                       r=executor ;;
    esac
  fi
  printf '%s' "$r"
}

# Drops state files for sessions that no longer exist.
state_gc() {
  local f s
  for f in "$PRAMA_BUS_DIR"/state/*.env; do
    [ -f "$f" ] || continue
    s=${f##*/} s=${s%.env}
    tmx_gone "$s" && state_remove "$s"
  done
}

# ── Closed sessions: what `prama-agent restore` brings back ─────────────────
# closed/<session>/ holds a copy of the session's spec (spec.env, args, brief) and, once it ended, meta:
# CLOSED=closed (someone closed it through prama) | exited (its supervisor finished) | vanished (it
# just ended), and when. Data like the state: never sourced, private, no secrets.
closed_dir() { printf '%s/closed/%s' "$PRAMA_BUS_DIR" "$(slugify "$1")"; }

# session_archive <session> [reason] — refreshes the copy while the state exists; the first reason
# recorded wins. The conversation id reported by the hooks outlives the health file (a restart wipes it).
session_archive() {
  local s=$1 reason=${2:-} f d sid a
  is_internal_session "$s" && return 0
  f=$(state_file "$s") d=$(closed_dir "$s")
  if [ -f "$f" ]; then
    ( umask 077; mkdir -p "$d" ) || return 0
    sid=$(health_get "$s" AGENT_SID "$(_kv_get "$d/spec.env" AGENT_SID)")
    cp -f "$f" "$d/spec.env.tmp.$$" && mv -f "$d/spec.env.tmp.$$" "$d/spec.env" || return 0
    for a in args brief; do
      if [ -f "${f%.env}.$a" ]; then cp -f "${f%.env}.$a" "$d/$a"; else rm -f "$d/$a"; fi
    done
    [ -z "$sid" ] || _kv_merge "$d/spec.env" "$s" "AGENT_SID=$sid"
  fi
  if [ -n "$reason" ] && [ -f "$d/spec.env" ] && [ -z "$(_kv_get "$d/meta" CLOSED)" ]; then
    _kv_merge "$d/meta" "$s" "CLOSED=$reason" "CLOSED_TS=${EPOCHSECONDS:-$(date +%s)}"
  fi
  return 0
}

# closed_rows → "epoch|session|reason" of the saved sessions not running now, newest first. No
# reason yet means nothing recorded how it ended (a reboot, a killed server): it vanished.
closed_rows() {
  local d s ts
  local -A live=()
  # One list of the running sessions, not a has-session per saved one (up to PRAMA_CLOSED_KEEP).
  while IFS= read -r s; do [ -n "$s" ] && live[$s]=1; done < <(tmx list-sessions -F '#{session_name}' 2>/dev/null)
  for d in "$PRAMA_BUS_DIR"/closed/*/; do
    [ -f "${d}spec.env" ] || continue
    s=${d%/}; s=${s##*/}
    [ -n "${live[$s]:-}" ] && continue
    ts=$(_kv_get "${d}meta" CLOSED_TS)
    [ -n "$ts" ] || ts=$(stat -c %Y "${d}spec.env" 2>/dev/null || printf 0)
    printf '%s|%s|%s\n' "$ts" "$s" "$(_kv_get "${d}meta" CLOSED vanished)"
  done | sort -t'|' -k1,1nr
}

# Keeps the newest PRAMA_CLOSED_KEEP (30) saved sessions; a running one is never dropped.
closed_prune() {
  local limit=${PRAMA_CLOSED_KEEP:-30} s
  [[ "$limit" =~ ^[0-9]+$ ]] || limit=30
  while IFS='|' read -r _ s _; do
    [ -n "$s" ] && valid_session_name "$s" && rm -rf -- "$(closed_dir "$s")"
  done < <(closed_rows | tail -n +$(( limit + 1 )))
}

# ── Task queues (maildir-style: one file per task, atomic rename to claim) ──
queue_dir() { _slug "$1"; printf '%s/inbox/%s' "$PRAMA_BUS_DIR" "$_S"; }

# queue_push <target> <text>
queue_push() {
  local d f
  d=$(queue_dir "$1")
  mkdir -p "$d/new" "$d/cur"
  f=$(printf '%s/new/%s-%05d-%s.task' "$d" "$(date +%s%N)" "$$" "$RANDOM")
  printf '%s' "$2" > "$f.tmp" && mv -f "$f.tmp" "$f"
}

# queue_push_front <target> <text> — puts a task back at the head of the queue (a delivery that
# failed keeps its turn).
queue_push_front() {
  local d f
  d=$(queue_dir "$1")
  mkdir -p "$d/new" "$d/cur"
  f=$(printf '%s/new/0000000000000000000-%05d-%s.task' "$d" "$$" "$RANDOM")
  printf '%s' "$2" > "$f.tmp" && mv -f "$f.tmp" "$f"
}

# queue_pop <target> → prints the oldest task and removes it; returns 1 if empty.
# Safe with several concurrent consumers: only one rename of a given file succeeds.
queue_pop() {
  local d f claimed
  d=$(queue_dir "$1")
  [ -d "$d/new" ] || return 1
  mkdir -p "$d/cur"
  for f in "$d"/new/*.task; do
    [ -f "$f" ] || continue
    claimed="$d/cur/$(basename "$f").$$"
    if mv "$f" "$claimed" 2>/dev/null; then
      cat "$claimed"
      rm -f "$claimed"
      return 0
    fi
  done
  return 1
}

queue_len() {
  local d n=0 f
  d=$(queue_dir "$1")
  for f in "$d"/new/*.task; do [ -f "$f" ] && (( n++ )); done
  printf '%d' "$n"
}

queue_clear() { rm -rf "$PRAMA_BUS_DIR"/inbox/* 2>/dev/null || true; }

# ── Event log (JSON Lines) ──────────────────────────────────────────────────
json_escape() {
  local s=${1:-} out='' c i
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}
  if [[ "$s" == *[$'\x01'-$'\x1f']* ]]; then
    for ((i = 0; i < ${#s}; i++)); do
      c=${s:i:1}
      if [[ "$c" == [$'\x01'-$'\x1f'] ]]; then
        printf -v c '\\u%04x' "'$c"
      fi
      out+=$c
    done
    s=$out
  fi
  printf '%s' "$s"
}

# bus_event <event> <from> <to> <text> [rc]
# redact_text <text> → the text without secrets: values of the secrets prama loaded (providers.env,
# telegram) and anything shaped like a key or token. Used for the bus log, memory and bug reports.
# redact_into <text> → RT (no subshell: bus_event runs it for every message); redact_text prints it.
declare -ga REDACT_VALS=()
REDACT_READY=0
redact_into() {
  local t=$1 v name
  if (( ! REDACT_READY )); then
    REDACT_READY=1
    while read -r _ _ name; do
      name=${name%%=*}
      [[ "$name" =~ (_API_KEY|_TOKEN|_SECRET|_PASSWORD)$ ]] || continue
      v=${!name:-}
      (( ${#v} >= 8 )) && REDACT_VALS+=("$v")
    done < <(declare -p 2>/dev/null | grep -E '^declare -[-a-zA-Z]* [A-Za-z0-9_]*(_API_KEY|_TOKEN|_SECRET|_PASSWORD)=')
  fi
  for v in ${REDACT_VALS[@]+"${REDACT_VALS[@]}"}; do t=${t//"$v"/***}; done
  # Nothing shaped like a secret: no sed to run (the common case).
  if [[ ! "$t" =~ (sk-|gh[pousr]_|github_pat_|xox[abpr]-|AIza|AKIA|[Bb]earer\ |[0-9]{6,}:|([Aa][Pp][Ii][_-]?[Kk][Ee][Yy]|[Tt][Oo][Kk][Ee][Nn]|[Ss][Ee][Cc][Rr][Ee][Tt]|[Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd])[\"\' ]*[:=]) ]]; then
    RT=$t; return 0
  fi
  RT=$(printf '%s' "$t" | sed -E \
    -e 's/(sk-(ant-)?[A-Za-z0-9_-]{16,})/***/g' \
    -e 's/(github_pat_[A-Za-z0-9_]{20,})/***/g' \
    -e 's/(AKIA[0-9A-Z]{16})/***/g' \
    -e 's/([Bb]earer )[A-Za-z0-9._~+\/=-]{16,}/\1***/g' \
    -e 's/(gh[pousr]_[A-Za-z0-9]{20,})/***/g' \
    -e 's/(xox[abpr]-[A-Za-z0-9-]{10,})/***/g' \
    -e 's/([0-9]{6,}:[A-Za-z0-9_-]{30,})/***/g' \
    -e 's/(AIza[0-9A-Za-z_-]{30,})/***/g' \
    -e 's/((api[_-]?key|token|secret|password)["'\'' ]*[:=][ "'\'']*)[^ "'\'',;]{8,}/\1***/Ig')
}
redact_text() { local RT; redact_into "$1"; printf '%s' "$RT"; }

# The bus log keeps the newest PRAMA_EVENTS_MAX_KB (20 MB) and one older file: called by the
# watchdog's full passes, never on the hot path. Readers follow the file by name (tail -F).
events_rotate() {
  local f="$PRAMA_BUS_DIR/events.jsonl" max=${PRAMA_EVENTS_MAX_KB:-20480} kb
  [[ "$max" =~ ^[0-9]+$ ]] && (( max > 0 )) || return 0
  [ -f "$f" ] || return 0
  kb=$(du -k "$f" 2>/dev/null | cut -f1)
  [[ "$kb" =~ ^[0-9]+$ ]] && (( kb > max )) || return 0
  # The new file goes in with one rename, so the name is never missing: a writer either holds the old
  # file's lock (and moves to the new one once it is free) or opens the new one.
  {
    command -v flock >/dev/null 2>&1 && flock 9
    ( umask 077; : > "$f.new" ) && ln -f "$f" "$f.1" && mv -f "$f.new" "$f"
  } 9>>"$f"
  rm -f "$f.new"
  return 0
}

bus_event() {
  local ev=$1 from=$2 to=$3 text=$4 rc=${5:-}
  local line RT
  redact_into "$text"; text=$RT
  line=$(printf '{"ts":"%s","event":"%s","from":"%s","to":"%s","text":"%s"%s}' \
    "$(date -Iseconds)" "$(json_escape "$ev")" "$(json_escape "$from")" "$(json_escape "$to")" \
    "$(json_escape "$text")" "${rc:+,\"rc\":$rc}")
  # flock keeps concurrent writers from interleaving long lines
  local f="$PRAMA_BUS_DIR/events.jsonl" try wrote=0
  for try in 1 2 3; do
    {
      command -v flock >/dev/null 2>&1 && flock 9
      # Rotated while this writer waited for the lock: the line belongs in the new file, under its lock.
      if (( try == 3 )) || [ /dev/fd/9 -ef "$f" ]; then printf '%s\n' "$line" >&9; wrote=1; fi
    } 9>>"$f"
    (( wrote )) && break
  done
  case $ev in started|stopped) audit_sink "agent_$ev" session "$to" by "$from" detail "$text" ;; esac
  return 0
}

# ── External audit log (PRAMA_AUDIT_SINK; docs/GUIDE.md, "An external audit log") ──
# Off unless set. One JSON line per intervention (agent started or stopped, merge, notice created,
# acknowledged or closed), appended to file:/path or POSTed to an https:// URL. A line that cannot be
# delivered waits in a private spool and goes first next time, so the log keeps its order. The URL never
# reaches a command line (it can carry a token): curl reads it from a config on a file descriptor.
audit_sink_target() {
  local s=${PRAMA_AUDIT_SINK:-}
  case $s in
    '') return 1 ;;
    file:/*) printf 'file %s' "${s#file:}" ;;
    https://*) [[ "$s" =~ [[:space:]\"\\] ]] && return 2; printf 'https %s' "$s" ;;
    *) return 2 ;;
  esac
}

# The sink as it can be shown: a file's path, or a URL's scheme and host only.
audit_sink_display() {
  local s=${PRAMA_AUDIT_SINK:-}
  case $s in https://*) s=${s#https://}; s=${s%%[/?#]*}; s=${s##*@}; printf 'https://%s/…' "$s" ;; *) printf '%s' "$s" ;; esac
}

audit_sink_spool() { printf '%s' "$PRAMA_STATE_HOME/audit-sink.spool.jsonl"; }

_audit_sink_put() {
  local kind=$1 where=$2 line=$3
  case $kind in
    file)
      [[ "$where" == /* ]] || return 1
      ( umask 077; { command -v flock >/dev/null 2>&1 && flock -w 5 9; printf '%s\n' "$line" >&9; } 9>>"$where" ) 2>/dev/null ;;
    https)
      command -v curl >/dev/null 2>&1 || return 1
      printf '%s' "$line" | curl -fsS -o /dev/null --max-time "${PRAMA_AUDIT_SINK_TIMEOUT:-5}" -X POST \
        -H 'Content-Type: application/json' --data-binary @- -K <(printf 'url = "%s"\n' "$where") 2>/dev/null ;;
    *) return 1 ;;
  esac
}

# audit_sink <event> [key value]… — never fails its caller.
audit_sink() {
  local t kind where ev=$1 line sp k v RT i=0 host
  t=$(audit_sink_target) || return 0
  kind=${t%% *} where=${t#* }
  shift
  host=${PRAMA_HOST_ID:-$(hostname -s 2>/dev/null || uname -n)}
  local -a args=(--arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg event "$ev" --arg host "$host" --arg user "$(id -un 2>/dev/null)" --arg prama "${VERSION:-}")
  local filter='{ts:$ts, event:$event, host:$host, user:$user, prama:$prama'
  while (( $# >= 2 )); do
    k=$1 v=$2; shift 2
    [[ "$k" =~ ^[a-z_]+$ ]] || continue
    redact_into "$v"
    args+=(--arg "v$i" "$RT"); filter+=", $k:\$v$i"; i=$((i + 1))
  done
  line=$(jq -nc "${args[@]}" "$filter}" 2>/dev/null) || return 0
  sp=$(audit_sink_spool)
  (
    umask 077
    exec 8>>"$sp.lock" 2>/dev/null || exit 0
    command -v flock >/dev/null 2>&1 && flock -w 10 8
    # What waited goes first; whatever still cannot go waits again, with this line after it.
    if [ -s "$sp" ]; then
      local rest="$sp.$$" l sent=1
      : > "$rest"
      while IFS= read -r l; do
        if (( sent )) && _audit_sink_put "$kind" "$where" "$l"; then continue; fi
        sent=0; printf '%s\n' "$l" >> "$rest"
      done < "$sp"
      mv -f "$rest" "$sp"
      (( sent )) || { printf '%s\n' "$line" >> "$sp"; exit 0; }
      rm -f "$sp"
    fi
    _audit_sink_put "$kind" "$where" "$line" || printf '%s\n' "$line" >> "$sp"
  ) 2>/dev/null
  return 0
}

# ── Process telemetry (one ps snapshot shared by every helper) ──────────────
declare -gA PS_COMM=() PS_CPU=() PS_RSS=() PS_ETIME=() PS_PPID=() PS_CHILDREN=() PS_TTY=()
PS_SNAP_AT=0
AGENT_COMM_RE='^(claude|agy|opencode|node)$'
AGENT_BIN_RE='^(claude|agy|opencode)$'

snapshot_procs() {
  local now=${EPOCHSECONDS:-$(date +%s)}
  (( now - PS_SNAP_AT < 2 )) && return 0
  # A subshell ($(…)) cannot refresh its parent's cache: a new snapshot there is thrown away when it
  # returns, so every agent in a loop paid a full ps of the host. Reuse the parent's while it is recent.
  # Only display paths reuse it: the watchdog's own shell never fills this cache, so the screen and
  # process checks behind what it types are always fresh. Keep it that way.
  local ttl=${PRAMA_PS_SUBSHELL_TTL:-15}; [[ "$ttl" =~ ^[0-9]+$ ]] || ttl=15
  (( BASH_SUBSHELL > 0 && PS_SNAP_AT > 0 && now - PS_SNAP_AT < ttl )) && return 0
  PS_COMM=() PS_CPU=() PS_RSS=() PS_ETIME=() PS_PPID=() PS_CHILDREN=() PS_TTY=()
  local pid ppid cpu rss etime tty comm
  while read -r pid ppid cpu rss etime tty comm; do
    [ -z "$pid" ] && continue
    PS_COMM[$pid]=$comm
    PS_CPU[$pid]=$cpu
    PS_RSS[$pid]=$rss
    PS_ETIME[$pid]=$etime
    PS_PPID[$pid]=$ppid
    PS_TTY[$pid]=$tty
    PS_CHILDREN[$ppid]+="$pid "
  done < <(ps -eo pid=,ppid=,%cpu=,rss=,etime=,tty=,comm= 2>/dev/null)
  PS_SNAP_AT=$now
}

# Finds the agent process under a pane (breadth-first over descendants).
resolve_pane_agent_pid() {
  local pane_pid=$1 queue p c depth=0
  [[ "$pane_pid" =~ ^[0-9]+$ ]] || return 0   # the session ended in the meantime
  snapshot_procs
  queue=("$pane_pid")
  while (( ${#queue[@]} )) && (( depth < 4 )); do
    local next=()
    for p in "${queue[@]}"; do
      [[ "${PS_COMM[$p]:-}" =~ $AGENT_COMM_RE ]] && { printf '%s' "$p"; return 0; }
      for c in ${PS_CHILDREN[$p]:-}; do next+=("$c"); done
    done
    queue=("${next[@]}")
    (( depth++ ))
  done
  printf '%s' "$pane_pid"
}

# Prints "cpu|rssMB|etime|comm" for a pid.
get_proc_metrics() {
  local pid=$1
  snapshot_procs
  if [ -z "$pid" ] || [ -z "${PS_COMM[$pid]:-}" ]; then
    printf '0.0|0MB|0s|dead'
    return 0
  fi
  printf '%s|%sMB|%s|%s' "${PS_CPU[$pid]:-0.0}" "$(( ${PS_RSS[$pid]:-0} / 1024 ))" "${PS_ETIME[$pid]:-0s}" "${PS_COMM[$pid]}"
}

get_host_telemetry() {
  local l1="0.00" _rest mem_total=0 mem_avail=0 k v _u
  [ -r /proc/loadavg ] && read -r l1 _rest < /proc/loadavg
  if [ -r /proc/meminfo ]; then
    while read -r k v _u; do
      case "$k" in
        MemTotal:) mem_total=$v ;;
        MemAvailable:) mem_avail=$v; break ;;
      esac
    done < /proc/meminfo
  fi
  local pct=0
  (( mem_total > 0 )) && pct=$(( (mem_total - mem_avail) * 100 / mem_total ))
  printf '%s|%d|%d' "$l1" "$pct" "$(( (mem_total - mem_avail) / 1024 ))"
}

# ── States for display (published by the watchdog each pass) ───────────────
# state_view_load fills ST_VIEW once per command when the watchdog's file is fresh; session_state_view
# answers from it, or reads the screen. Never use it to decide whether to type into a session.
declare -gA ST_VIEW=()
ST_VIEW_AT=-1
state_view_load() {
  (( ST_VIEW_AT >= 0 )) && return 0
  ST_VIEW=() ST_VIEW_AT=0
  local f="$PRAMA_BUS_DIR/states.view" k v ts=0 now
  [ -f "$f" ] || return 0
  now=${EPOCHSECONDS:-$(date +%s)}
  while IFS='=' read -r k v; do
    [ -n "$k" ] || continue
    if [ "$k" = TS ]; then ts=$v; continue; fi
    [[ "$v" =~ ^[A-Z]+$ ]] && ST_VIEW[$k]=$v
  done < "$f"
  [[ "$ts" =~ ^[0-9]+$ ]] || ts=0
  # Two missed passes and it is no longer the fleet's picture.
  local ttl=${PRAMA_STATE_VIEW_TTL:-15}; [[ "$ttl" =~ ^[0-9]+$ ]] || ttl=15
  if (( now - ts > ttl )); then ST_VIEW=(); return 0; fi
  ST_VIEW_AT=$ts
}
session_state_view() {
  state_view_load
  if [ -n "${ST_VIEW[$1]:-}" ]; then printf '%s' "${ST_VIEW[$1]}"; else bus_session_state "$1"; fi
}

# Classifies what a session is doing from its last screen lines. Prints a STATE word:
# DEAD | BOT | STANDBY | DAEMON | BLOCKED | WAITING | WORKING | SHELL | READY
# WAITING: a dialog only a person can answer. Nothing is typed there: in Claude Code, Enter on a
# permission dialog means "Yes", whatever was pasted first.
detect_session_state() {
  local s=$1 pane_dead=${2:-0} pcmd=${3:-}
  if [ "$pane_dead" = "1" ]; then printf 'DEAD'; return; fi
  if [ "$s" = "${PRAMA_SESSION_PREFIX}-telegram-bot" ]; then printf 'BOT'; return; fi
  local snippet
  snippet=$(tmx_capture "$s" 12)
  if [[ "$snippet" == *"PRAMA_STANDBY"* || "$snippet" == *"AGENTE FINALIZADO"* || "$snippet" == *"AGENT EXITED"* ]]; then printf 'STANDBY'
  elif [[ "$snippet" == *"PRAMA_DAEMON"* ]]; then printf 'DAEMON'
  # A block reported by the CLI's own hooks wins over "Working…" text still on the screen.
  elif _hook_block_info "$s" >/dev/null; then printf 'BLOCKED'
  elif screen_dialog "$snippet"; then printf 'WAITING'
  elif _screen_working "$snippet"; then printf 'WORKING'
  elif session_block_info "$s" "$snippet" >/dev/null; then printf 'BLOCKED'
  elif [[ "$pcmd" =~ ^(bash|sh|zsh|fish)$ ]] && ! session_has_agent_process "$s"; then printf 'SHELL'
  else printf 'READY'
  fi
}

# Screen patterns of a blocked agent (login, auth, quota, trust dialog, model picker…).
# Only the last lines are inspected and only when the agent is not working, so text the agent
# prints about these topics while coding does not count. Order matters: first match wins.
BLOCK_PATTERNS=(
  'login|please run /login|run /login to|not logged in|select login method|login required|log in to continue'
  'auth|invalid api key|authentication_error|authentication failed|oauth token has expired|token has expired|missing authentication header|no auth credentials|unauthorized|api key not valid'
  'credit|credit balance is too low|credits balance is too low|out of credits|insufficient credits|insufficient balance|payment required|billing'
  'limit|usage limit reached|hit your limit|limit will reset|rate limit|rate_limit|too many requests|quota exceeded|individual quota|quota reached|resource_exhausted|overloaded'
  'trust|do you trust the files|trust this folder|project you created or one you trust'
  'model|model not found|model_not_found|unrecognized_model|issue with the selected model|not a valid model|select model|choose a model'
)

# _screen_own_lines <text> → the screen without the messages typed into the agent (see below).
_screen_own_lines() {
  printf '%s\n' "$1" | strip_ansi_stream | LC_ALL=C awk '
      /^[ \t]*$/ { next }
      /^([ \t|]|│)*(>|❯|›)/ || /\[(ALERTA PRAMA|PRAMA|TAREA|REPORTE|BROADCAST|TASK|REPORT|QUEUED TASK)/ { msg = 1; next }
      msg && (/^[ \t]*(─|━|═|-)(─|━|═|-)(─|━|═|-)/ || /^[ \t]*(⏺|●|✻|✶|✳|⎿|╭|╰)/) { msg = 0 }
      !msg { print }'
}

# _screen_working <text> → 0 when the CLI's own lines say it is in the middle of a turn. The words
# alone are not enough: an agent writes "Working directory…" too. Rules from real screens and from
# Herdr's agent manifests (Apache-2.0): Claude's footer and spinner line, agy's lowercase footer and
# Braille spinner.
_screen_working() {
  local own; own=$(_screen_own_lines "$1")
  [[ "${own,,}" == *"esc to interrupt"* ]] && return 0
  # Byte-wise (LC_ALL=C), so it means the same in every locale: a range like [⠁-⣿] is an error in
  # some ("Invalid collation character"). Braille is U+2800-28FF: E2 A0-A3 80-BF.
  LC_ALL=C grep -qE -e '^[[:space:]]*(─){3,}[[:space:]]*esc to cancel' \
           -e $'^[[:space:]]*(\xe2[\xa0-\xa3][\x80-\xbf])+[[:space:]]+[^[:space:]]' \
           -e '^[[:space:]]*(✻|✶|✳|✽|✢|·|\*)[[:space:]]+[^[:space:]].*…' \
           -e '^[[:space:]]*([^[:alnum:][:space:]]+[[:space:]]+)?(Thinking|Working|Synthesizing|Running)(…|\.\.\.)' <<< "$own"
}

# screen_dialog <text> → 0 when the screen shows a dialog that only a person can answer (a permission,
# a question). Anchored to what a CLI draws at the bottom, so text that merely quotes one does not count:
# the keys footer in the last lines, or the question with its numbered options. The folder-trust dialog
# is left to the BLOCKED rules, which name it.
screen_dialog() {
  local low=${1,,} line q=0 opt=0
  local -a all=()
  mapfile -t all < <(printf '%s\n' "$low" | grep -v '^[[:space:]]*$')
  (( ${#all[@]} )) || return 1
  [[ "$low" == *"trust this folder"* || "$low" == *"do you trust"* ]] && return 1
  local n=${#all[@]} i stop
  stop=$(( n > 5 ? n - 5 : 0 ))
  # From the bottom up: an input box below means the agent is at its prompt, and whatever looks like a
  # dialog above it is only being quoted. (The dialog's own options start with "❯ 1.")
  for (( i = n - 1; i >= stop; i-- )); do
    line=${all[i]}
    [[ "$line" =~ ^[[:space:]]*(─|━|═)(─|━|═)(─|━|═) ]] && return 1
    [[ "$line" =~ ^[[:space:]]*❯ && ! "$line" =~ ^[[:space:]]*❯[[:space:]]*[0-9]+\. ]] && return 1
    # Claude Code: "Esc to cancel · Tab to amend", "Enter to select · … to navigate · Esc to cancel"
    [[ "$line" =~ ^[[:space:]]*(esc\ to\ cancel|enter\ to\ confirm|enter\ to\ select)[[:space:]]+·[[:space:]] ]] && return 0
    # …and its plan approval, which has no such footer (under its third option)
    [[ "$line" =~ ^[[:space:]]*shift\+tab\ to\ approve\ with\ this\ feedback ]] && return 0
  done
  for (( i = n > 2 ? n - 2 : 0; i < n; i++ )); do
    line=${all[i]}
    # agy: its keys footer ("↑↓ navigate · tab amend", "… · esc skip")
    [[ "$line" == *navigate* && ( "$line" == *"tab amend"* || "$line" == *"esc skip"* ) ]] && return 0
  done
  for line in "${all[@]}"; do
    [[ "$line" =~ ^[[:space:]]*(do\ you\ want\ to\ proceed\?|would\ you\ like\ to\ proceed\?|do\ you\ want\ to\ allow\ this\ connection\?|requesting\ permission\ for:) ]] && q=1
    [[ "$line" =~ ^[[:space:]]*(❯[[:space:]]*)?1\.[[:space:]] ]] && opt=1
    [[ "$line" =~ ^[[:space:]]*mcp\ server\ .*requests\ your\ input[[:space:]]*$ ]] && return 0
  done
  (( q && opt ))
}

# screen_block_reason <text> [reasons_re] → prints "reason|matching line"; returns 1 when nothing
# matches. reasons_re limits the categories considered (e.g. 'login|trust|model').
screen_block_reason() {
  local text=$1 only=${2:-} entry reason pats line low
  local -a lines=()
  # Ignore messages typed into the agent (prompt echo "> …", prama's own [TAREA/ALERTA…] texts):
  # they quote problems, they are not the agent being blocked. A message is skipped whole, from its
  # prompt marker to the input box border or the agent's next output: CLIs wrap long messages
  # themselves (a narrow cockpit pane), so its continuation lines carry no marker.
  # Byte-wise alternations (LC_ALL=C): mawk, the default awk on Debian/Ubuntu, does not handle
  # multibyte characters inside [...] brackets.
  mapfile -t lines < <(_screen_own_lines "$text" | tail -n 8)
  for entry in "${BLOCK_PATTERNS[@]}"; do
    reason=${entry%%|*} pats=${entry#*|}
    [ -z "$only" ] || [[ "$reason" =~ ^($only)$ ]] || continue
    for line in "${lines[@]}"; do
      low=${line,,}
      # Notices that do not stop the agent: Claude Code's "run /login to restore Remote Control"
      # (only the phone link is lost; the agent keeps working, it was reported blocked for days).
      [[ "$low" == *"restore remote control"* ]] && continue
      if [[ "$low" =~ $pats ]]; then
        line=${line#"${line%%[![:space:]│|>]*}"}
        printf '%s|%s' "$reason" "${line:0:140}"
        return 0
      fi
    done
  done
  return 1
}

strip_ansi_stream() { sed -E 's/\x1b\[[0-9;?]*[ -\/]*[@-~]//g; s/\x1b\][^\x07]*\x07//g'; }

# session_block_info <session> [snippet] → "reason|detail"; returns 1 when the agent is not blocked.
# Hook-reported health (deterministic) wins; the screen is the fallback for dialogs that appear
# before hooks run (login, trust, model picker) and for CLIs without hooks.
# _limit_reset_at <session> <blocked at> <now> → when the usage window behind a limit block resets:
# the latest one still to come of the windows at 100 % (its own numbers and its account's), else one
# that has reset since the block. Fails when no window explains it.
_limit_reset_at() {
  local s=$1 ts=$2 now=$3 f win pct at soon=0 past=0
  for f in "$(quota_file "$s")" "$(account_quota_file "$(state_get "$s" AGENT)" "$(state_get "$s" PROFILE default)")"; do
    for win in 5H 7D; do
      pct=$(_kv_get "$f" "Q_$win") at=$(_kv_get "$f" "Q_${win}_RESET")
      [[ "$pct" =~ ^[0-9]+$ && "$at" =~ ^[0-9]+$ ]] && (( pct >= 100 )) || continue
      if (( at > now )); then (( at > soon )) && soon=$at
      elif (( at > ts && at > past )); then past=$at; fi
    done
  done
  if (( soon )); then printf '%s' "$soon"; elif (( past )); then printf '%s' "$past"; else return 1; fi
}

# _hook_block_info <session> → "reason|detail" while the CLI's hooks report it blocked. A limit whose
# window is known holds until that window resets: a prompt before then only fails again. Other
# transient failures (a limit with no known reset, overload, server errors) expire after
# PRAMA_BLOCK_TTL: the next prompt either works or fails again and re-reports. Auth/credit/model need a
# human or a change.
_hook_block_info() {
  local s=$1 reason ts now until
  [ "$(health_get "$s" HEALTH)" = blocked ] || return 1
  reason=$(health_get "$s" REASON error) ts=$(health_get "$s" TS 0)
  [[ "$ts" =~ ^[0-9]+$ ]] || ts=0
  now=${EPOCHSECONDS:-$(date +%s)}
  if [ "$reason" = limit ] && until=$(_limit_reset_at "$s" "$ts" "$now"); then
    (( until > now )) || return 1
  elif [[ "$reason" =~ ^(limit|error)$ ]] && (( now - ts > ${PRAMA_BLOCK_TTL:-900} )); then
    return 1
  fi
  printf '%s|%s' "$reason" "$(health_get "$s" DETAIL)"
}

session_block_info() {
  local s=$1 snippet=${2-}
  _hook_block_info "$s" && return 0
  [ -n "$snippet" ] || snippet=$(tmx_capture "$s" 12)
  # Hooks that report on this agent (healthy, or a block that expired) are authoritative for quota,
  # credit and auth failures (the CLI reports those itself); the screen only adds the dialogs shown
  # before hooks run. Otherwise a coordinator that is merely *reading* about a 429 — or the old
  # error text of an expired block — would keep the agent blocked and its queue stalled.
  if [ -n "$(health_get "$s" HEALTH)" ]; then
    screen_block_reason "$snippet" 'login|trust|model'
  else
    screen_block_reason "$snippet"
  fi
}

# True when an agent CLI runs somewhere under the session's pane. The supervisor runs the agent
# as a child of bash, so tmux's pane_current_command alone always says "bash".
session_has_agent_process() {
  local ppid apid
  ppid=$(tmx display-message -p -t "=$1:" '#{pane_pid}' 2>/dev/null) || return 1
  snapshot_procs   # populate the cache in this shell; the $(...) below runs in a subshell
  apid=$(resolve_pane_agent_pid "$ppid")
  [ -n "$apid" ] && [[ "${PS_COMM[$apid]:-}" =~ $AGENT_COMM_RE ]]
}

# Agent processes running outside the prama tmux server (no SSH-drop protection).
# Prints "pid|tty|comm|cpu%|MB|etime|cwd" lines.
find_unmanaged_agents() {
  snapshot_procs
  declare -A in_prama=()
  local tp
  while IFS= read -r tp; do [ -n "$tp" ] && in_prama[$tp]=1; done < <(tmx list-panes -a -F '#{pane_pid}' 2>/dev/null)
  local pid p hops managed
  for pid in "${!PS_COMM[@]}"; do
    [[ "${PS_COMM[$pid]}" =~ $AGENT_BIN_RE ]] || continue
    managed=0; p=$pid; hops=0
    while [ -n "$p" ] && (( p > 1 && hops < 32 )); do
      [ -n "${in_prama[$p]:-}" ] && { managed=1; break; }
      p=${PS_PPID[$p]:-}
      (( hops++ ))
    done
    (( managed )) && continue
    # skip children of another agent process (sub-processes of the same CLI)
    [[ "${PS_COMM[${PS_PPID[$pid]:-0}]:-}" =~ $AGENT_BIN_RE ]] && continue
    printf '%s|%s|%s|%s%%|%sMB|%s|%s\n' "$pid" "${PS_TTY[$pid]}" "${PS_COMM[$pid]}" "${PS_CPU[$pid]}" \
      "$(( ${PS_RSS[$pid]:-0} / 1024 ))" "${PS_ETIME[$pid]}" "$(readlink -f "/proc/$pid/cwd" 2>/dev/null || echo '?')"
  done
}
