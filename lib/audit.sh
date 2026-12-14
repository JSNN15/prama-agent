#!/usr/bin/env bash
# lib/audit.sh — The security posture of this installation, for the person and for whoever approves it
# Copyright 2026 Julian Neira Nova
# Licensed under the Apache License, Version 2.0
#
# Public API (see docs/ARCHITECTURE.md):
#   subcmd_audit    prama-agent audit [--json] [--strict]
#
# Read-only. Each finding is ok, info or warn; --strict exits 1 when there is any warn. docs/SECURITY-REVIEW.md
# explains each check and what prama does and does not do.

_audit_perm() { stat -L -c '%a %U' "$1" 2>/dev/null || stat -L -f '%Lp %Su' "$1" 2>/dev/null; }

# Names that usually hold secrets (.env, .env.local, .mcp.json with its server keys, key files…).
_audit_secret_name() {
  case ${1##*/} in
    .env|.env.*|*.env|.mcp.json|.npmrc|.pypirc|.netrc|*.pem|*.key|*.p12|*.pfx|id_rsa*|id_ed25519*|*secret*|*credential*|*token*) return 0 ;;
  esac
  return 1
}

# _audit_production_host → why the map calls this host production ("" when it does not, or there is no map).
_audit_production_host() {
  declare -F eco_load >/dev/null && eco_load 2>/dev/null || return 0
  local h id
  for h in ${ECO_HOSTS[@]+"${ECO_HOSTS[@]}"}; do
    [ "${ECO_HOST[$h.tier]:-}" = production ] && _eco_is_here "$h" && { printf 'the map calls this host production (hosts/%s.md)' "$h"; return 0; }
  done
  for id in ${ECO_APPS[@]+"${ECO_APPS[@]}"}; do
    [ "${ECO_APP[$id.tier]:-}" = production ] && [ -n "${ECO_APP[$id.host]:-}" ] && _eco_is_here "${ECO_APP[$id.host]}" \
      && { printf 'the map has production applications on this host (%s)' "$id"; return 0; }
  done
  return 0
}

# _audit_mounts <launch: 1 prama launches agents here> → rows for zones (and their worktrees) that a running
# container sees through a bind mount. Only where mounts come from and go is read (sv_bind_mounts).
_audit_mounts() {
  command -v docker >/dev/null 2>&1 || command -v podman >/dev/null 2>&1 || return 0
  local m rc i name dir wt hit c src dst n=0 found=0 lvl=warn
  m=$(sv_bind_mounts); rc=$?
  (( rc == 2 )) && [ -z "$m" ] && { _audit_add info containers "mounts" "a container tool is installed but cannot list containers here: zones were not checked against bind mounts"; return 0; }
  [ -n "$m" ] && n=$(grep -c . <<< "$m")
  (( $1 )) || lvl=info
  for i in "${!ZONES[@]}"; do
    name=${ZONES[$i]} dir=${ZONE_DIRS[$i]:-}
    [ -d "$dir" ] || continue
    hit=$(sv_mounts_of "$dir" "$m" | head -n 1)
    if [ -n "$hit" ]; then
      IFS=$'\t' read -r c src dst <<< "$hit"
      found=1
      _audit_add "$lvl" containers "mounted zone" "zone $name ($dir) is mounted in container $c at $dst (from $src): a merge there is a deploy$( (( $1 )) || printf ' (context only: prama merges nothing here)'). Point the zone at a clone, or PRAMA_MERGE_MODE=pr"
      continue
    fi
    wt="${PRAMA_WORKTREE_ROOT:-$(dirname "$dir")/.prama-worktrees}/$(basename "$dir")"
    hit=$(sv_mounts_of "$wt" "$m" | head -n 1)
    [ -n "$hit" ] || continue
    IFS=$'\t' read -r c src dst <<< "$hit"
    found=1
    _audit_add "$lvl" containers "mounted worktrees" "the worktrees of zone $name ($wt) are inside a bind mount of container $c ($src → $dst): what agents write there, that container sees"
  done
  (( found )) || _audit_add ok containers "mounts" "no zone or worktree is in a running container's bind mount ($n bind mounts checked)"
  return 0
}

subcmd_audit() {
  local json=0 strict=0
  while (( $# )); do
    case $1 in --json) json=1 ;; --strict) strict=1 ;; *) die "$(_t 'Usage: prama-agent audit [--json] [--strict]')" ;; esac
    shift
  done
  local -a rows=()
  local warns=0
  _audit_add() { rows+=("$1"$'\t'"$2"$'\t'"$3"$'\t'"$4"); [ "$1" = warn ] && warns=$((warns + 1)); return 0; }

  # Installation: what code runs, and who can change it.
  local rev='' tag='' clean=yes p
  rev=$(git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null)
  tag=$(git -C "$REPO_ROOT" describe --tags --exact-match 2>/dev/null)
  [ -n "$(git --no-optional-locks -C "$REPO_ROOT" status --porcelain --untracked-files=no 2>/dev/null)" ] && clean=no
  if [ -n "$tag" ] && [ "$clean" = yes ]; then _audit_add ok install "version" "$VERSION at release $tag ($REPO_ROOT)"
  elif [ -n "$rev" ]; then _audit_add warn install "version" "$VERSION at commit $rev, not a release tag$( [ "$clean" = no ] && printf ', with local changes') ($REPO_ROOT)"
  else _audit_add info install "version" "$VERSION ($REPO_ROOT, not a git checkout)"; fi
  p=$(_audit_perm "$REPO_ROOT/lib")
  case ${p%% *} in *[2367]?|*?[2367]) _audit_add warn install "permissions" "$REPO_ROOT/lib is writable by others ($p)" ;; *) _audit_add ok install "permissions" "$REPO_ROOT/lib $p" ;; esac

  # What prama does here: launch agents (teams, fleet), or context only (the plugin, the inbox, the map).
  # Context only, prama adds no agents of its own: the user's privileges and yolo are then the same risk
  # as any Claude Code session of this user, and they are reported as such (not hidden).
  local launch=1 same='the same risk as any Claude Code session of this user: prama launches no agents here'
  if launch_allowed; then _audit_add info policy "launch" "prama can launch agents and teams (PRAMA_LAUNCH=0 makes this host context only)"
  else launch=0; _audit_add ok policy "launch" "context only$( [ -n "${HOST_LAUNCH:-}" ] && printf ' (host policy)'): prama launches no agents; the plugin, the inbox and the map work"; fi

  # The user agents run as.
  local g risky=''
  for g in $(id -Gn 2>/dev/null); do case $g in sudo|wheel|admin|docker|lxd|libvirt|disk|root) risky+="${risky:+ }$g" ;; esac; done
  if [ "$(id -u)" = 0 ] && (( ! launch )); then _audit_add warn user "root" "Claude Code sessions run as root here: anything they do, they do as root"
  elif [ "$(id -u)" = 0 ]; then _audit_add warn user "root" "agents run as root: anything an agent does, it does as root"
  elif [ -n "$risky" ] && (( ! launch )); then _audit_add info user "groups" "$(id -un) is in $risky: $same"
  elif [ -n "$risky" ]; then _audit_add warn user "groups" "$(id -un) is in $risky: an agent can reach root or other users' data through them"
  else _audit_add ok user "groups" "$(id -un), no privileged groups"; fi

  # Policy.
  local hostcfg=${PRAMA_SYSTEM_CONFIG_DIR:+$PRAMA_SYSTEM_CONFIG_DIR/config.env}
  if [ -n "$hostcfg" ] && [ -f "$hostcfg" ]; then _audit_add ok policy "host file" "$hostcfg ($(_audit_perm "$hostcfg"))"
  else _audit_add info policy "host file" "no host policy file (an administrator can fix the policy in ${PRAMA_SYSTEM_CONFIG_DIR:-/etc/prama-agent}/config.env)"; fi
  if ! perm_allowed yolo; then _audit_add ok policy "yolo" "agents always ask before acting"
  elif (( ! launch )); then _audit_add info policy "yolo" "allowed, but $same (PRAMA_ALLOW_YOLO=0 forbids it)"
  else _audit_add warn policy "yolo" "agents may run without confirmations (PRAMA_ALLOW_YOLO=0 forbids it)"; fi
  _audit_add info policy "providers" "${PRAMA_PROFILES:-default}"
  _audit_add info policy "agents" "${AGENTS[*]:-}"
  [ "${PRAMA_MERGE_MODE:-local}" = pr ] && _audit_add ok policy "merges" "as pull requests" || _audit_add info policy "merges" "local merges into the base branch (PRAMA_MERGE_MODE=pr makes them pull requests)"
  (( ${PRAMA_DEFAULT_REMOTE:-0} )) && _audit_add info policy "remote control" "on by default: sessions are reachable from claude.ai with your account" \
    || _audit_add info policy "remote control" "off by default"
  if telegram_enabled; then _audit_add warn policy "telegram" "the Telegram bridge is on: summaries$( (( ${PRAMA_TG_SCREENS:-1} )) && printf ' and screen captures') leave this host"
  else _audit_add ok policy "telegram" "off"; fi
  # The external audit log: where interventions go, and whether they get there.
  local st sp nsp=0 tgt
  tgt=$(audit_sink_display)
  if [ -n "${HOST_AUDIT_SINK_BAD:-}" ]; then
    _audit_add warn policy "audit sink" "the host policy sets PRAMA_AUDIT_SINK in a way prama cannot read as a plain line: interventions are not logged"
  elif st=$(audit_sink_target); then
    sp=$(audit_sink_spool); [ -s "$sp" ] && nsp=$(grep -c . "$sp")
    if (( nsp )); then
      _audit_add warn policy "audit sink" "$nsp events not delivered to $tgt yet: they wait in $sp and go first next time"
    elif [ "${st%% *}" = file ] && { [ -e "${st#* }" ] && [ ! -w "${st#* }" ] || { [ ! -e "${st#* }" ] && [ ! -w "$(dirname "${st#* }")" ]; }; }; then
      _audit_add warn policy "audit sink" "$tgt cannot be written by $(id -un): events wait in $sp"
    else
      _audit_add ok policy "audit sink" "agents started and stopped, merges and notices go to $tgt, append-only$( [ -n "${HOST_AUDIT_SINK:-}" ] && printf ' (host policy)')"
    fi
  elif [ -n "${PRAMA_AUDIT_SINK:-}" ]; then
    _audit_add warn policy "audit sink" "PRAMA_AUDIT_SINK must be file:/absolute/path or https://… (no spaces or quotes): nothing is logged"
  else
    _audit_add info policy "audit sink" "no external audit log (PRAMA_AUDIT_SINK=file:/path or https://…; off by default)"
  fi

  # Files copied into every worktree, and into the tree where merges are tested: a secret there is one more
  # copy in each agent's branch.
  local wf secrets=''
  for wf in ${PRAMA_WORKTREE_COPY_FILES:-}; do _audit_secret_name "$wf" && secrets+="${secrets:+ }$wf"; done
  if [ -n "$secrets" ]; then _audit_add warn policy "worktree files" "copied into every worktree and merge test: $secrets (secrets duplicated in each agent's branch; PRAMA_WORKTREE_COPY_FILES=\"\" copies none)"
  elif [ -n "${PRAMA_WORKTREE_COPY_FILES:-}" ]; then _audit_add info policy "worktree files" "copied into worktrees: $PRAMA_WORKTREE_COPY_FILES"
  else _audit_add ok policy "worktree files" "none copied into worktrees"; fi

  # Zones and their worktrees inside a running container's bind mount: a merge there is a deploy.
  _audit_mounts "$launch"

  # Claude Code's own settings, as far as a file says.
  local cs="$HOME/.claude/settings.json" mode=''
  if [ -r "$cs" ]; then
    mode=$(jq -r '.permissions.defaultMode // empty' "$cs" 2>/dev/null)
    case $mode in bypassPermissions) _audit_add warn claude "default mode" "$cs starts every session without confirmations" ;;
                  '') _audit_add ok claude "default mode" "not set in ~/.claude/settings.json" ;;
                  *) _audit_add info claude "default mode" "$mode" ;; esac
  fi
  # Messages between sessions on different machines: a production host (by the map) should ask first.
  local prod_why=''
  prod_why=$(_audit_production_host)
  if [ -r "$cs" ] && [ "$(jq -r '.isolatePeerMachines // false' "$cs" 2>/dev/null)" = true ]; then
    _audit_add ok claude "peer machines" "messages to sessions on other machines need approval (isolatePeerMachines)"
  elif [ -n "$prod_why" ]; then
    _audit_add warn claude "peer machines" "$prod_why, and messages from your sessions on other machines need no approval (isolatePeerMachines: true in $cs asks first)"
  elif [ -r "$cs" ]; then
    _audit_add info claude "peer machines" "messages between your sessions on different machines need no approval (isolatePeerMachines: true asks first)"
  fi
  local mf
  for mf in /etc/claude-code/managed-settings.json "/Library/Application Support/ClaudeCode/managed-settings.json"; do
    [ -r "$mf" ] && _audit_add ok claude "managed settings" "$mf"
  done
  if [ -r "$HOME/.claude/plugins/installed_plugins.json" ] && grep -q '"prama@' "$HOME/.claude/plugins/installed_plugins.json" 2>/dev/null; then
    _audit_add ok claude "plugin" "prama installed: its hooks record every session's state in $(sessions_dir) and add the ecosystem map to each session's context"
  else
    _audit_add info claude "plugin" "prama plugin not installed (prama-agent plugin install)"
  fi

  # Private state.
  p=$(_audit_perm "$PRAMA_STATE_HOME")
  case ${p%% *} in 700) _audit_add ok state "directory" "$PRAMA_STATE_HOME $p" ;; *) _audit_add warn state "directory" "$PRAMA_STATE_HOME is $p (expected 700)" ;; esac
  local f
  for f in "$PRAMA_CONFIG_HOME/config.env" "$PRAMA_CONFIG_HOME/providers.env" "$PRAMA_CONFIG_HOME/telegram.env" \
           ${PRAMA_SYSTEM_CONFIG_DIR:+"$PRAMA_SYSTEM_CONFIG_DIR/providers.env" "$PRAMA_SYSTEM_CONFIG_DIR/telegram.env"}; do
    [ -f "$f" ] || continue
    p=$(_audit_perm "$f")
    # config.env holds settings; providers.env and telegram.env hold keys: only the user reads those.
    case ${f##*/}:${p%% *} in
      config.env:600|config.env:400|config.env:644|config.env:640|*:600|*:400) _audit_add ok state "config" "$f $p" ;;
      *) _audit_add warn state "config" "$f is $p (keys must be 600)" ;;
    esac
  done

  # The ecosystem map ends up in every session's context: who can change it matters.
  local d
  if d=$(eco_dir 2>/dev/null); then
    if git -C "$d" rev-parse --git-dir >/dev/null 2>&1; then
      _audit_add ok ecosystem "map" "$d (git: $(git -C "$d" remote get-url origin 2>/dev/null | sed -E 's#://[^/@]*@#://#' || echo 'no remote'))"
    else _audit_add warn ecosystem "map" "$d is not in a git repository: changes to what every session reads are not reviewed"; fi
  else _audit_add info ecosystem "map" "no ecosystem map (PRAMA_ECOSYSTEM)"; fi
  [ -n "${PRAMA_HOSTS:-}" ] && _audit_add info ecosystem "other hosts" "read over your SSH: $PRAMA_HOSTS"

  # Where prama itself connects (Claude Code's own traffic is Claude Code's).
  local net="none on its own"
  telegram_enabled && net="api.telegram.org (Telegram bridge)"
  local mapnet=''
  d=$(eco_dir 2>/dev/null) && mapnet="; the map's git remote on prama-agent eco sync"
  if st=$(audit_sink_target) && [ "${st%% *}" = https ]; then
    [ "$net" = "none on its own" ] && net=''
    net+="${net:+; }$(audit_sink_display) for each logged event (PRAMA_AUDIT_SINK)"
  fi
  _audit_add info network "prama" "$net; github.com only on prama-agent update; ssh to PRAMA_HOSTS when prama-agent inbox runs (yours, or an agent's through /prama:inbox)$mapnet"

  if (( json )); then
    { for f in "${rows[@]}"; do printf '%s\n' "$f"; done; } | jq -R -s -c --arg v "$VERSION" --arg host "$(host_id)" --argjson w "$warns" \
      '{prama:$v, host:$host, warnings:$w, findings:[split("\n")[] | select(. != "") | split("\t") | {level:.[0], area:.[1], check:.[2], detail:.[3]}]}'
  else
    local lv area chk det
    for f in "${rows[@]}"; do
      IFS=$'\t' read -r lv area chk det <<< "$f"
      case $lv in
        ok)   printf ' %s✔%s %-10s %-15s %s\n' "${C_LIVE:-}" "${C_OFF:-}" "$area" "$chk" "$det" ;;
        warn) printf ' %s▲%s %-10s %-15s %s\n' "${C_BRASS:-}" "${C_OFF:-}" "$area" "$chk" "$det" ;;
        *)    printf ' • %-10s %-15s %s\n' "$area" "$chk" "$det" ;;
      esac
    done
    printf '\n %s\n' "$(_t '%s warnings · details and what each check means: docs/SECURITY-REVIEW.md' "$warns")"
  fi
  (( ! strict || warns == 0 ))
}
