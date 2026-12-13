#!/usr/bin/env bash
# lib/fleet.sh — Fleet management API (used by humans and by coordinator agents)
# Copyright 2026 Julian Neira Nova
# Licensed under the Apache License, Version 2.0
#
#   prama-agent fleet status [--json]
#   prama-agent fleet spawn <agent> <zone> [--role R] [--model M] [--effort E] [--preset P]
#                           [--profile X] [--name N] [--worktree B] [--task "…"] [--yolo|--ask|--plan]
#                           [--remote|--no-remote] [--json] [-- agent args]
#   prama-agent fleet kill <session>
#   prama-agent fleet model <session> <model>
#   prama-agent fleet edit <session> [--model M] [--effort E] [--preset P|none] [--profile X] [--perm P]
#   prama-agent fleet restart <session>
#   prama-agent fleet agents [--json] | presets | models [agent] | watchdog [status|start|stop|logs]
#
# Guard rails when the caller is an agent: it can never act on itself or on a coordinator, only on
# sessions inside PRAMA_FLEET_SCOPE (zone | children | all), and never grants more permissions than
# it has. spawn is capped by PRAMA_FLEET_MAX live agents. Every action lands in the event log.
# The caller is the pane the command runs under (prama_resolve_caller), else PRAMA_SESSION. These
# are guard rails against mistakes, not a security boundary: see SECURITY.md.

_fleet_caller() { printf '%s' "${PRAMA_SESSION:-operator}"; }

# _fleet_authorize <target> <action> → dies with a reason when not allowed.
_fleet_authorize() {
  local t=$1 action=$2 caller=${PRAMA_SESSION:-}
  require_session "$t"
  is_internal_session "$t" && die "$(_t "'%s' is an internal prama session." "$t")"
  [ -n "$caller" ] || return 0   # human operator
  [ "$t" = "$caller" ] && die "$(_t "An agent cannot apply '%s' to itself (%s)." "$action" "$t")"
  [ "$(session_role "$t")" = coordinator ] && die "$(_t "Agents cannot apply '%s' to a coordinator (%s)." "$action" "$t")"
  case "${PRAMA_FLEET_SCOPE:-zone}" in
    all) ;;
    children)
      [ "$(state_get "$t" PARENT)" = "$caller" ] || die "$(_t "'%s' was not launched by %s (PRAMA_FLEET_SCOPE=children)." "$t" "$caller")" ;;
    *)
      local tz cz tt ct
      tz=$(state_get "$t" ZONE) cz=$(state_get "$caller" ZONE)
      [ -n "$cz" ] && [ "$tz" = "$cz" ] || die "$(_t "'%s' is outside your zone (%s) (PRAMA_FLEET_SCOPE=zone)." "$t" "${cz:-?}")"
      # Several teams can share a zone: an agent of another team is not yours to manage.
      tt=$(session_team "$t") || tt=''
      ct=$(session_team "$caller") || ct=''
      [ -z "$tt" ] || [ "$tt" = "$ct" ] || die "$(_t "'%s' belongs to another team ('%s')." "$t" "$(team_name "$tt")")" ;;
  esac
}

# PID of the agent CLI running under a session's pane (empty when none).
_fleet_agent_pid() {
  local ppid apid
  ppid=$(tmx display-message -p -t "=$1:" '#{pane_pid}' 2>/dev/null) || return 0
  snapshot_procs
  apid=$(resolve_pane_agent_pid "$ppid")
  [ -n "$apid" ] && [ "$apid" != "$ppid" ] && [[ "${PS_COMM[$apid]:-}" =~ $AGENT_COMM_RE ]] && printf '%s' "$apid"
  return 0
}

# _fleet_restart_in_place <session> [KEY=VALUE…] — saves the new spec and makes the pane
# supervisor relaunch the agent (same pane, same conversation). Daemons pick it up next cycle.
_fleet_restart_in_place() {
  local s=$1; shift
  state_set "$s" "$@" RESTART_REQ=1
  local kv hm=()
  for kv in "$@"; do [[ "$kv" == MODEL=* ]] && hm=("$kv"); done   # until the agent reports its own
  health_set "$s" HEALTH=ok REASON= DETAIL= ${hm[@]+"${hm[@]}"}
  [ "$(session_role "$s")" = daemon ] && { ok "$(_t "'%s' will apply the new configuration on its next cycle." "$s")"; return 0; }
  local pid i
  pid=$(_fleet_agent_pid "$s")
  if [ -n "$pid" ]; then
    kill -TERM "$pid" 2>/dev/null || true
    for (( i = 0; i < 20; i++ )); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.5
    done
    kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null
  else
    # Supervisor waiting in its STANDBY menu: "r" relaunches (and applies the request).
    tmx send-keys -t "=$s:" r 2>/dev/null || true
  fi
  return 0
}

_fleet_json_row() {
  local s=$1 st info reason='' detail='' model
  st=$(session_state_view "$s")
  if [ "$st" = BLOCKED ]; then info=$(session_block_info "$s"); reason=${info%%|*} detail=${info#*|}; fi
  model=$(health_get "$s" MODEL "$(state_get "$s" MODEL)")
  local team='' tc
  if tc=$(session_team "$s"); then team=$(team_name "$tc"); fi
  printf '{"session":"%s","agent":"%s","zone":"%s","team":"%s","role":"%s","state":"%s","blocked_reason":"%s","blocked_detail":"%s","model":"%s","effort":"%s","preset":"%s","profile":"%s","perm":"%s","parent":"%s","queue":%d,"activity":"%s","started":"%s","quota":%s}' \
    "$(json_escape "$s")" "$(json_escape "$(state_get "$s" AGENT)")" "$(json_escape "$(state_get "$s" ZONE)")" \
    "$(json_escape "$team")" "$(session_role "$s")" "$st" "$(json_escape "$reason")" "$(json_escape "$detail")" "$(json_escape "$model")" \
    "$(json_escape "$(state_get "$s" EFFORT)")" "$(json_escape "$(state_get "$s" PRESET)")" \
    "$(json_escape "$(state_get "$s" PROFILE default)")" "$(state_get "$s" PERM)" \
    "$(json_escape "$(state_get "$s" PARENT)")" "$(queue_len "$s")" "$(health_get "$s" ACTIVITY)" \
    "$(state_get "$s" STARTED_AT)" "$(_fleet_quota_json "$s")"
}

# Usage telemetry from the agent's status line; null when there is no fresh data.
_fleet_quota_json() {
  local s=$1 ts k v out='' sep=''
  ts=$(quota_get "$s" Q_TS 0)
  [[ "$ts" =~ ^[0-9]+$ ]] || { printf 'null'; return 0; }
  if (( ${EPOCHSECONDS:-$(date +%s)} - ts >= ${PRAMA_QUOTA_STALE:-3600} )); then printf 'null'; return 0; fi
  for k in Q_5H:five_hour_pct Q_5H_RESET:five_hour_resets_at Q_7D:seven_day_pct Q_7D_RESET:seven_day_resets_at \
           CTX:context_pct; do
    v=$(quota_get "$s" "${k%%:*}")
    [[ "$v" =~ ^[0-9]+$ ]] || v=null
    out+="$sep\"${k#*:}\":$v"; sep=','
  done
  v=$(quota_get "$s" COST); [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]] || v=null
  printf '{%s,"cost_usd":%s,"updated":%s}' "$out" "$v" "$ts"
}

_fleet_status() {
  local json=0 s sep=''
  [ "${1:-}" = --json ] && json=1
  snapshot_procs; state_view_load
  if (( json )); then
    printf '['
    while IFS= read -r s; do printf '%s' "$sep"; _fleet_json_row "$s"; sep=','; done < <(prama_sessions)
    printf ']\n'
    return 0
  fi
  refresh_dimensions
  local n=0 st info model wd q l_def l_queue
  wd=$(watchdog_running && printf 'watchdog ●' || printf 'watchdog ○')
  _tv l_def 'default model'
  box_top "$(_t '⚑ FLEET')" "$wd · $(_t 'max %s' "${PRAMA_FLEET_MAX:-8}")" "$C_BORDER_HI"
  local depth ind
  while IFS='|' read -r s depth _; do
    (( n++ ))
    ind=''; (( depth )) && ind='└ '
    st=$(session_state_view "$s")
    model=$(health_get "$s" MODEL "$(state_get "$s" MODEL)")
    box_row "$C_BORDER_HI" "$ind$(state_badge "$st")  ${C_BOLD}$s${C_OFF}  ${C_MUTED}$(state_get "$s" AGENT) · $(session_role "$s") · ${model:-$l_def}${C_OFF}$( [ -n "$(state_get "$s" PRESET)" ] && printf ' · preset %s' "$(state_get "$s" PRESET)")"
    q=$(quota_label "$s")
    [ -n "$q" ] && box_row "$C_BORDER_HI" "    ${C_MUTED}◔ $q${C_OFF}"
    if [ "$st" = BLOCKED ]; then
      info=$(session_block_info "$s")
      box_row "$C_BORDER_HI" "    ${C_ERR}▲ ${info%%|*}${C_OFF} ${C_MUTED}$(truncate_cols "${info#*|}" $(( W - 20 )))${C_OFF}"
    fi
    if (( $(queue_len "$s") > 0 )); then
      _tv l_queue '%s queued task(s)' "$(queue_len "$s")"
      box_row "$C_BORDER_HI" "    ${C_BRASS}$l_queue${C_OFF}"
    fi
  done < <(prama_team_order)
  (( n == 0 )) && box_row "$C_BORDER_HI" "${C_MUTED}$(_t '(No active agents)')${C_OFF}"
  box_bottom "swarm · cockpit · fleet spawn|model|edit|restart|kill" "$C_BORDER_HI"
}

_fleet_spawn() {
  local agent='' zone='' name='' wt='' task='' json=0 arg m
  local role=executor profile=default perm=ask remote=${PRAMA_DEFAULT_REMOTE:-0}
  local a_exp=0 r_exp=0 p_exp=0 perm_exp=0 ftype=''
  (( ${PRAMA_SKIP_PERMISSIONS:-0} )) && perm=yolo
  local pass=()
  AGENT_MODEL='' AGENT_EFFORT='' PRESET='' BRIEF=''
  while (( $# )); do
    arg=$1
    case "$arg" in
      --role|-O)    role=${2:?$(_t '--role requires a role')}; r_exp=1; shift 2 ;;
      --model|-m)   AGENT_MODEL=${2:?$(_t '--model requires a model')}; shift 2 ;;
      --effort)     AGENT_EFFORT=${2:?$(_t '--effort requires a level')}; shift 2 ;;
      --preset)     PRESET=${2:?$(_t '--preset requires a name')}; shift 2 ;;
      --profile|-P) profile=${2:?$(_t '--profile requires a profile')}; p_exp=1; shift 2 ;;
      --name|-n)    name=${2:?$(_t '--name requires a name')}; shift 2 ;;
      --worktree|-w) wt=${2:?$(_t '--worktree requires a branch')}; shift 2 ;;
      --task)       task=${2:?$(_t '--task requires an instruction')}; shift 2 ;;
      --brief)      BRIEF=${2:?$(_t '--brief requires a text (what the assistant helps the operator with)')}; shift 2 ;;
      --type)       ftype=${2:?$(_t '--type requires the name of an agent type (prama-agent fleet type list)')}; shift 2 ;;
      --yolo)       perm=yolo; perm_exp=1; shift ;;
      --ask)        perm=ask; perm_exp=1; shift ;;
      --plan)       perm=plan; perm_exp=1; shift ;;
      --remote)     remote=1; shift ;;
      --no-remote)  remote=0; shift ;;
      --json)       json=1; shift ;;
      --)           shift; pass+=("$@"); break ;;
      *)
        if [ -z "$agent" ] && m=$(match_one "$arg" "${AGENTS[@]}"); then agent=$m; a_exp=1
        elif [ -z "$zone" ] && m=$(match_one "$arg" "${ZONES[@]}"); then zone=$m
        else die "$(_t "Unrecognized argument for fleet spawn: '%s'" "$arg")"; fi
        shift ;;
    esac
  done
  # A team's agent type gives the defaults; explicit flags win (the brief is joined to the type's).
  if [ -n "$ftype" ]; then
    _type_scope "$zone" ''
    type_load "$ftype" || die "$(_t "Unknown agent type: '%s' (prama-agent fleet type list)" "$ftype")"
    (( a_exp )) || { agent=${TY[AGENT]:-$agent}; a_exp=1; }
    (( r_exp )) || { role=${TY[ROLE]:-$role}; r_exp=1; }
    [ -n "$AGENT_MODEL" ] || AGENT_MODEL=${TY[MODEL]:-}
    [ -n "$AGENT_EFFORT" ] || AGENT_EFFORT=${TY[EFFORT]:-}
    (( perm_exp )) || { [ "${TY[PERM]:-}" = plan ] && perm=plan && perm_exp=1; }
    [ -z "$TY_BRIEF" ] || BRIEF="$TY_BRIEF${BRIEF:+$'\n\n'$BRIEF}"
    [ -n "$zone" ] || zone=$TY_ZONE
  fi
  (( perm_exp )) || perm=$(perm_cap_default "$perm")
  AGENT=$agent ROLE=$role PROFILE=$profile
  preset_apply_defaults "$a_exp" "$r_exp" "$p_exp" || exit 1
  agent=$AGENT role=$ROLE profile=$PROFILE
  [ -n "$agent" ] || die "$(_t 'Usage: prama-agent fleet spawn <%s> <zone> [options]' "${AGENTS[*]// /|}")"
  [ -n "$zone" ] || zone=$(state_get "${PRAMA_SESSION:-}" ZONE)
  [ -n "$zone" ] || die "$(_t 'Missing zone. Zones: %s' "${ZONES[*]}")"
  if [ -n "${PRAMA_SESSION:-}" ] && [ "${PRAMA_FLEET_SCOPE:-zone}" = zone ]; then
    local cz; cz=$(state_get "$PRAMA_SESSION" ZONE)
    [ -z "$cz" ] || [ "$cz" = "$zone" ] || die "$(_t 'You can only launch agents in your zone (%s).' "$cz")"
  fi
  [ "$role" = coordinator ] && [ -n "${PRAMA_SESSION:-}" ] && die "$(_t 'An agent cannot launch another coordinator.')"
  [ -n "$AGENT_MODEL" ] && _fleet_check_model "$agent" "$AGENT_MODEL"
  local live
  live=$(prama_sessions | grep -c . || true)
  (( live < ${PRAMA_FLEET_MAX:-8} )) || die "$(_t "Fleet limit reached (%s/%s). Close agents with 'prama-agent fleet kill'." "$live" "${PRAMA_FLEET_MAX:-8}")"
  [ -n "$name" ] && { valid_session_name "$name" || die "$(_t "Invalid name: '%s'" "$name")"; tmx_has "$name" && die "$(_t "Session '%s' already exists." "$name")"; }

  # An executor that joins an isolated team gets its own worktree, like the ones swarm launched:
  # without one it would edit the base checkout the coordinator integrates into.
  if [ -z "$wt" ] && [ "$role" = executor ] && [ -n "${PRAMA_SESSION:-}" ]; then
    local tc; tc=$(session_team "$PRAMA_SESSION") || tc=''
    if [ -n "$tc" ] && team_isolated "$tc"; then
      if [ -z "$name" ]; then
        local n=2 b; b=$(session_name_for "$agent" "$zone" executor ""); name=$b
        while tmx_has "$name" || [ -f "$(state_file "$name")" ]; do name="$b-$n"; (( n++ )); done
      fi
      wt=$(worker_branch "$(team_name "$tc")" "$name")
      info_msg "$(_t 'Isolated team: %s works on its own branch %s.' "$name" "$wt")" >&2
    fi
  fi
  PASS=(${pass[@]+"${pass[@]}"}) ONESHOT=0 PARALLEL=1 DAEMON_TASK='' DAEMON_INTERVAL=60
  local out
  out=$(launch_agent "$agent" "$zone" "$role" "$perm" "$remote" "$profile" "$wt" porcelain "$name") || exit 1
  out=${out##*$'\n'}
  if [ -n "$task" ]; then
    # With its sender, like any message an agent receives (a daemon gets the bare task as its prompt).
    if [ "$role" = daemon ]; then queue_push "$out" "$task"
    else queue_push "$out" "$(_t '[TASK FROM %s]: %s' "$(_fleet_caller)" "${task//$'\n'/ }")"; fi
    bus_event queued "$(_fleet_caller)" "$out" "$task"
  fi
  if (( json )); then
    printf '{"session":"%s","agent":"%s","zone":"%s","role":"%s","model":"%s","preset":"%s","task_queued":%s}\n' \
      "$(json_escape "$out")" "$agent" "$(json_escape "$zone")" "$role" "$(json_escape "$AGENT_MODEL")" \
      "$(json_escape "$PRESET")" "$([ -n "$task" ] && echo true || echo false)"
  else
    printf '%s\n' "$out"
    [ -n "$task" ] && info_msg "$(_t 'Initial task queued: the watchdog delivers it when the agent is ready.')" >&2
  fi
}

_fleet_kill() {
  local s=${1:-}
  [ -n "$s" ] || die "$(_t 'Usage: prama-agent fleet kill <session>')"
  _fleet_authorize "$s" kill
  tmx_kill "$s"
  state_remove "$s"
  bus_event stopped "$(_fleet_caller)" "$s" "fleet kill"
  ok "$(_t "Session '%s' closed." "$s")"
}

# agy silently falls back to its default model on an unknown id, so ids are checked against
# `agy models` (skipped when the list cannot be fetched).
_fleet_check_model() {
  local agent=$1 model=$2 list
  [ "$agent" = agy ] && agent_installed agy || return 0
  list=$(timeout 20 agy models 2>/dev/null | grep -v '^Fetching') || return 0
  [ -n "$list" ] || return 0
  awk -F'\t' -v m="$model" '$1 == m || $2 == m { f = 1 } END { exit !f }' <<< "$list" && return 0
  die "$(_t "agy does not know the model '%s'. Available: %s" "$model" "$(cut -f1 <<< "$list" | tr '\n' ' ')")"
}

# Model changes always restart the agent with --model (claude/agy) or a new opencode config.
# Typing "/model X" into claude is NOT used: it also saves X as the user's global default.
_fleet_model() {
  local s=${1:-} model=${2:-}
  [ -n "$s" ] && [ -n "$model" ] || die "$(_t 'Usage: prama-agent fleet model <session> <model>')"
  valid_model "$model" || die "$(_t "Invalid model: '%s'" "$model")"
  _fleet_authorize "$s" model
  _fleet_check_model "$(state_get "$s" AGENT)" "$model"
  _fleet_restart_in_place "$s" "MODEL=$model"
  bus_event model "$(_fleet_caller)" "$s" "$model"
  ok "$(_t "'%s' restarts with model %s (same conversation)." "$s" "$model")"
}

_fleet_edit() {
  local s=${1:-}
  [ -n "$s" ] || die "$(_t 'Usage: prama-agent fleet edit <session> [--model M] [--effort E] [--preset P|none] [--profile X] [--perm ask|plan|yolo]')"
  shift
  _fleet_authorize "$s" edit
  local kv=() v
  while (( $# )); do
    case "$1" in
      --model|-m) v=${2:?}; valid_model "$v" || die "$(_t 'Invalid model')"; _fleet_check_model "$(state_get "$s" AGENT)" "$v"
                  kv+=("MODEL=$v"); shift 2 ;;
      --effort)   v=${2:?}; [[ "$v" =~ ^(|low|medium|high|xhigh|max)$ ]] || die "--effort: low|medium|high|xhigh|max"; kv+=("EFFORT=$v"); shift 2 ;;
      --preset)   v=${2:?}; [ "$v" = none ] && v=''
                  [ -z "$v" ] || preset_find "$v" >/dev/null || die "$(_t "Unknown preset: '%s'" "$v")"
                  _preset_check_caller "$v" || exit 1
                  kv+=("PRESET=$v"); shift 2 ;;
      --profile|-P) v=${2:?}; profile_allowed "$v" || die "$(_t "The '%s' profile is not allowed on this host (PRAMA_PROFILES=%s)." "$v" "${PRAMA_PROFILES:-}")"
                  is_in "$v" "${AVAILABLE_PROFILES[@]}" || die "$(_t "Unknown profile: '%s'" "$v")"; kv+=("PROFILE=$v"); shift 2 ;;
      --perm)     v=${2:?}; is_in "$v" "${AVAILABLE_PERM_MODES[@]}" || die "--perm: ${AVAILABLE_PERM_MODES[*]}"
                  [ "$(session_role "$s")" = reader ] && [ "$v" != plan ] && die "$(_t 'A reader is always plan.')"
                  perm_allowed "$v" || die "$(_t 'This host does not allow yolo (PRAMA_ALLOW_YOLO=0): use --ask or --plan.')"
                  if [ -n "${PRAMA_SESSION:-}" ] && (( $(perm_rank "$v") > $(perm_rank "$(state_get "$PRAMA_SESSION" PERM ask)") )); then
                    die "$(_t "An agent cannot raise another's permissions above its own (%s)." "$(state_get "$PRAMA_SESSION" PERM ask)")"
                  fi
                  kv+=("PERM=$v"); shift 2 ;;
      *) die "$(_t "Unrecognized option for fleet edit: '%s'" "$1")" ;;
    esac
  done
  (( ${#kv[@]} )) || die "$(_t 'Nothing to change. Options: --model --effort --preset --profile --perm')"
  _fleet_restart_in_place "$s" "${kv[@]}"
  bus_event edited "$(_fleet_caller)" "$s" "${kv[*]}"
  ok "$(_t "'%s' restarts with: %s" "$s" "${kv[*]}")"
}

_fleet_restart() {
  local s=${1:-}
  [ -n "$s" ] || die "$(_t 'Usage: prama-agent fleet restart <session>')"
  _fleet_authorize "$s" restart
  _fleet_restart_in_place "$s"
  bus_event restarted "$(_fleet_caller)" "$s" "fleet restart"
  ok "$(_t "'%s' restarted (same conversation)." "$s")"
}

# _fleet_agents [--json] — the agents that can be launched, each account's last known quota and a
# cost hint, so a coordinator picks by task and cost and never launches on an exhausted account.
# Quota comes from the agents' status lines (account_quota_file); "unknown" until one has run.
_fleet_agents() {
  local json=0 a p f now sep='' q5 q7 r5 r7 ts st hint use warn=${PRAMA_QUOTA_WARN:-90} l_q bts bdet
  [ "${1:-}" = --json ] && json=1
  now=${EPOCHSECONDS:-$(date +%s)}
  if (( json )); then printf '['
  else printf '%s%s%s\n' "$C_BOLD" "$(_t 'Agents you can launch (the quota is per account and shared by all its agents):')" "$C_OFF"; fi
  for a in "${AGENTS[@]}"; do
    agent_installed "$a" || continue
    local profiles=(default)
    for f in "$PRAMA_BUS_DIR/accounts/$(slugify "$a")"-*.quota; do
      [ -f "$f" ] || continue
      p=${f##*/}; p=${p#"$(slugify "$a")-"}; p=${p%.quota}
      [ "$p" != default ] && profile_allowed "$p" && profiles+=("$p")
    done
    for p in "${profiles[@]}"; do
      f=$(account_quota_file "$a" "$p")
      q5=$(_kv_get "$f" Q_5H) q7=$(_kv_get "$f" Q_7D) r5=$(_kv_get "$f" Q_5H_RESET) r7=$(_kv_get "$f" Q_7D_RESET)
      ts=$(_kv_get "$f" Q_TS)
      [[ "$q5" =~ ^[0-9]+$ ]] || q5=''
      [[ "$q7" =~ ^[0-9]+$ ]] || q7=''
      # A window whose reset time has passed starts again from zero.
      [ -n "$q5" ] && [[ "$r5" =~ ^[0-9]+$ ]] && (( r5 <= now )) && q5=0
      [ -n "$q7" ] && [[ "$r7" =~ ^[0-9]+$ ]] && (( r7 <= now )) && q7=0
      bts=$(_kv_get "$f" BLOCKED_TS 0); bdet=''
      [[ "$bts" =~ ^[0-9]+$ ]] && (( now - bts < ${PRAMA_ACCOUNT_BLOCK_TTL:-3600} )) && bdet=$(_kv_get "$f" BLOCKED_DETAIL)
      st=unknown
      if [ -n "$bdet" ]; then st=blocked
      elif [ -n "$q5$q7" ]; then
        st=ok
        if (( ${q5:-0} >= 100 || ${q7:-0} >= 100 )); then st=exhausted
        elif (( ${q5:-0} >= warn || ${q7:-0} >= warn )); then st=low; fi
      fi
      case "$a" in
        claude) _tv hint 'haiku: cheapest (reading, search, mechanical edits) · sonnet: most code · opus: design and delicate changes' ;;
        agy)    _tv hint "Gemini models: 'prama-agent fleet models agy'" ;;
        opencode) _tv hint "OpenRouter models: 'prama-agent fleet models opencode' (:free ones cost nothing but may keep your prompts)" ;;
        *)      hint='' ;;
      esac
      use="$a"; [ "$p" = default ] || use+=" --profile $p"
      if (( json )); then
        printf '%s{"agent":"%s","profile":"%s","status":"%s","five_hour_pct":%s,"five_hour_resets_at":%s,"seven_day_pct":%s,"seven_day_resets_at":%s,"updated":%s,"blocked":%s,"hint":"%s"}' \
          "$sep" "$(json_escape "$a")" "$(json_escape "$p")" "$st" "${q5:-null}" \
          "$( [[ "$r5" =~ ^[0-9]+$ ]] && printf '%s' "$r5" || printf null)" "${q7:-null}" \
          "$( [[ "$r7" =~ ^[0-9]+$ ]] && printf '%s' "$r7" || printf null)" \
          "$( [[ "$ts" =~ ^[0-9]+$ ]] && printf '%s' "$ts" || printf null)" \
          "$( [ -n "$bdet" ] && printf '"%s"' "$(json_escape "$bdet")" || printf null)" "$(json_escape "$hint")"
        sep=','
      else
        l_q=''
        [ -n "$q5" ] && l_q+="5h $q5%"
        [ -n "$q7" ] && l_q+="${l_q:+ · }7d $q7%"
        case $st in
          exhausted) local r=$r7; (( ${q5:-0} >= 100 )) && r=$r5
                     printf '  %s⛔ %-22s %s%s\n' "$C_ERR" "$use" "$(_t 'exhausted (%s), resets %s' "$l_q" "$(_fmt_reset "$r")")" "$C_OFF" ;;
          blocked)   printf '  %s⛔ %-22s %s%s\n' "$C_ERR" "$use" "$(_t 'blocked by its quota %s ago: %s' "$(( (now - bts) / 60 ))m" "$bdet")" "$C_OFF" ;;
          low)       printf '  %s◔ %-22s %s%s\n' "$C_BRASS" "$use" "$(_t 'near the limit (%s)' "$l_q")" "$C_OFF" ;;
          ok)        printf '  %s✔ %-22s%s %s\n' "$C_LIVE" "$use" "$C_OFF" "$l_q" ;;
          *)         printf '  %s? %-22s%s %s\n' "$C_MUTED" "$use" "$C_OFF" "$(_t 'quota not known yet')" ;;
        esac
        [ -n "$hint" ] && printf '      %s%s%s\n' "$C_MUTED" "$hint" "$C_OFF"
      fi
    done
  done
  (( json )) && printf ']\n'
  return 0
}

_fleet_presets() {
  local n f desc any=0 l_any
  _tv l_any 'any agent'
  printf '%sPresets%s %s\n' "$C_BOLD" "$C_OFF" "$(_t '(skill-based profiles; --preset <name>):')"
  while IFS= read -r n; do
    any=1
    f=$(preset_find "$n")
    PRESET=$n preset_load "$n" >/dev/null 2>&1
    desc=${PRESET_KV[DESCRIPTION]:-}
    printf '  %s%-18s%s %s %s(%s%s)%s\n' "$C_NEON" "$n" "$C_OFF" "$desc" "$C_MUTED" \
      "${PRESET_KV[AGENT]:-$l_any}" "${PRESET_KV[MODEL]:+ · ${PRESET_KV[MODEL]}}" "$C_OFF"
  done < <(preset_names)
  (( any )) || printf '%s\n' "$(_t '  (none) — create one in %s/presets/<name>.env' "$PRAMA_CONFIG_HOME")"
  printf '\n%s%s%s ' "$C_BOLD" "$(_t 'Agents:')" "$C_OFF"
  local a
  for a in "${AGENTS[@]}"; do
    if agent_installed "$a"; then printf '%s✔ %s%s  ' "$C_LIVE" "$a" "$C_OFF"; else printf '%s✖ %s%s  ' "$C_MUTED" "$a" "$C_OFF"; fi
  done
  printf '\n'
}

_fleet_models() {
  local agent=${1:-}
  case "$agent" in
    claude|'')
      printf '%s\n' "$(_t 'claude:   opus · sonnet · haiku · fable  (aliases) or a full id, e.g. claude-opus-5-5')" ;;
  esac
  case "$agent" in
    opencode|'')
      if agent_installed opencode; then
        printf '%s\n' "$(_t 'opencode: (provider/model; free = :free suffix)')"
        timeout 30 opencode models openrouter 2>/dev/null | sed 's/^/  /' | head -n "${PRAMA_MODELS_LIMIT:-400}"
      else
        printf '%s\n' "$(_t 'opencode: not installed (npm i -g @opencode/cli). Format: openrouter/<provider>/<model>')"
      fi ;;
  esac
  case "$agent" in
    agy|'')
      if agent_installed agy; then
        printf '%s\n' "$(_t 'agy:      (id  name)')"
        timeout 30 agy models 2>/dev/null | grep -v '^Fetching' | sed 's/^/  /'
      else
        printf '%s\n' "$(_t 'agy:      not installed')"
      fi ;;
  esac
}

_fleet_watchdog() {
  case "${1:-status}" in
    start)  watchdog_ensure force && ok "$(_t 'Watchdog running (%s).' "$(watchdog_session)")" ;;
    stop)   touch "$PRAMA_BUS_DIR/watchdog.stopped" 2>/dev/null
            tmx_kill "$(watchdog_session)" && ok "$(_t 'Watchdog stopped.')" ;;
    logs)   tmx_capture "$(watchdog_session)" "${2:-60}" ;;
    tick)   declare -gA W_PREV=() W_READY=() W_QGROUP=() W_QALERTED=() W_WAIT=() W_ACT=(); W_ONE_SHOT=1; watchdog_tick ;;   # one pass (scripts, cron, tests)
    status) if watchdog_running; then ok "$(_t 'Watchdog running (%s).' "$(watchdog_session)")"
            else warn "$(_t 'Watchdog stopped (it starts by itself when an agent is launched).')"; fi ;;
    *)      die "$(_t 'Usage: prama-agent fleet watchdog [status|start|stop|logs|tick]')" ;;
  esac
}

# Hooks are how prama learns, without reading the screen, that an agent is working, idle or
# blocked (and why). Claude gets them per session (--settings); agy only reads them from
# ~/.gemini/config/hooks.json, where prama keeps one named entry.
_fleet_hooks() {
  case "${1:-status}" in
    status)
      printf '%s\n' "$(_t 'claude:  per session (--settings %s)%s' "$PRAMA_STATE_HOME/hooks/claude-settings.json" \
        "$( (( ${PRAMA_HOOKS:-1} )) || _t ' — disabled (PRAMA_HOOKS=0)')")"
      if agy_hooks_installed; then printf '%s\n' "$(_t 'agy:     installed in %s ("prama-agent" entry)' "$(agy_hooks_file)")"
      else printf '%s\n' "$(_t 'agy:     not installed (installed when agy is launched; or: prama-agent fleet hooks install)')"; fi
      if (( ${PRAMA_STATUSLINE:-1} )); then printf '%s\n' "$(_t 'statusline (quota): enabled')"
      else printf '%s\n' "$(_t 'statusline (quota): disabled (PRAMA_STATUSLINE=0)')"; fi ;;
    install)   PRAMA_HOOKS=1 agy_hooks_ensure && ok "$(_t 'agy hooks installed in %s.' "$(agy_hooks_file)")" \
                 || die "$(_t 'Could not write %s (has agy never run, is jq missing, or is the JSON invalid?).' "$(agy_hooks_file)")" ;;
    uninstall) agy_hooks_remove && ok "$(_t "Removed the 'prama-agent' entry from %s." "$(agy_hooks_file)")" ;;
    *) die "$(_t 'Usage: prama-agent fleet hooks [status|install|uninstall]')" ;;
  esac
}

_fleet_help() {
  case $PRAMA_UI_LANG in
    es) _fleet_help_es ;;
    *)  _fleet_help_en ;;
  esac
}

_fleet_help_en() {
  cat <<EOF
${C_BOLD}prama-agent fleet${C_OFF} — fleet management (for humans and coordinators)

  status [--json]                         state, blocks and their reason, model, preset, queue, quota
  spawn <agent> <zone> [options]          launches an extra agent (prints the session name)
        --role R --model M --effort E --preset P --profile X --name N --worktree B
        --task "initial instruction" --yolo|--ask|--plan --remote|--no-remote --json
  model <session> <model>                 changes the model (restart in the same pane, same conversation)
  edit <session> --model/--effort/--preset/--profile/--perm …
  restart <session>                       relaunches the agent, keeping the conversation
  kill <session>                          closes the agent
  restore [<session>|--all|--json]        brings back sessions that ended, with their conversation
  agents [--json]                         agents you can launch, each account's quota and a cost hint
  type [list|add|rm] <name> …             the team's agent types: --role assistant|executor|reader --agent A
                                          [--model M] [--plan] --brief "…"; launch one with spawn --type <name>
  presets                                 available presets and installed agents
  models [claude|opencode|agy]            accepted models
  watchdog [status|start|stop|logs|tick]  fleet watchdog (alerts, quota and queue delivery)
  hooks [status|install|uninstall]        claude/agy health hooks

From an agent (PRAMA_SESSION set) you cannot act on yourself or on a coordinator,
and only within PRAMA_FLEET_SCOPE=${PRAMA_FLEET_SCOPE:-zone}. At most ${PRAMA_FLEET_MAX:-8} live agents.
EOF
}

_fleet_help_es() {
  cat <<EOF
${C_BOLD}prama-agent fleet${C_OFF} — gestión de la flota (para humanos y coordinadores)

  status [--json]                         estado, bloqueos y motivo, modelo, preset, cola, cuota
  spawn <agente> <zona> [opciones]        lanza un agente extra (imprime el nombre de la sesión)
        --role R --model M --effort E --preset P --profile X --name N --worktree B
        --task "instrucción inicial" --yolo|--ask|--plan --remote|--no-remote --json
  model <sesión> <modelo>                 cambia el modelo (reinicio en el mismo panel, misma conversación)
  edit <sesión> --model/--effort/--preset/--profile/--perm …
  restart <sesión>                        relanza el agente conservando la conversación
  kill <sesión>                           cierra el agente
  restore [<sesión>|--all|--json]         trae de vuelta sesiones que terminaron, con su conversación
  agents [--json]                         agentes que se pueden lanzar, cuota de cada cuenta y costo
  type [list|add|rm] <nombre> …           los tipos de agente del equipo: --role assistant|executor|reader --agent A
                                          [--model M] [--plan] --brief "…"; lanza uno con spawn --type <nombre>
  presets                                 presets disponibles y agentes instalados
  models [claude|opencode|agy]            modelos aceptados
  watchdog [status|start|stop|logs|tick]  vigilante de la flota (alertas, cuota y entrega de colas)
  hooks [status|install|uninstall]        hooks de salud de claude/agy

Desde un agente (PRAMA_SESSION definido) no se puede actuar sobre uno mismo ni sobre un coordinador,
y solo dentro de PRAMA_FLEET_SCOPE=${PRAMA_FLEET_SCOPE:-zone}. Máximo ${PRAMA_FLEET_MAX:-8} agentes vivos.
EOF
}

# ── Restore: sessions that ended, back with their conversation ──────────────
# restore                 what can come back (--json)
# restore <session>       one of them, closed or not: same spec, same folder, same conversation
# restore --all           the ones that ended without anyone closing them, coordinators first
_fleet_restore() {
  case ${1:-} in
    ''|list|ls)  _fleet_restore_list ;;
    --json)      _fleet_restore_list --json ;;
    --all|-a)    _fleet_restore_all ;;
    -h|--help|help) printf '%s\n' "$(_t 'Usage: prama-agent restore [<session>|--all|--json]')" ;;
    -*)          die "$(_t 'Usage: prama-agent restore [<session>|--all|--json]')" ;;
    *)           _fleet_restore_one "$1" ;;
  esac
}

_fleet_restore_list() {
  local ts s reason l sep='' n=0 spec
  closed_prune
  [ "${1:-}" = --json ] && printf '['
  [ "${1:-}" = --json ] || printf ' %s%s%s\n' "$C_BOLD" "$(_t 'Sessions you can bring back (prama-agent restore <session>):')" "$C_OFF"
  while IFS='|' read -r ts s reason; do
    [ -n "$s" ] || continue
    spec="$(closed_dir "$s")/spec.env" n=$(( n + 1 ))
    if [ "${1:-}" = --json ]; then
      printf '%s{"session":"%s","reason":"%s","closed":%d,"role":"%s","agent":"%s","zone":"%s","team":"%s"}' "$sep" \
        "$s" "$reason" "$ts" "$(_kv_get "$spec" ROLE)" "$(_kv_get "$spec" AGENT)" \
        "$(json_escape "$(_kv_get "$spec" ZONE)")" "$(_kv_get "$spec" TEAM)"
      sep=','
    else
      case $reason in
        closed) _tv l 'closed' ;;
        exited) _tv l 'finished' ;;
        *)      l="$C_BRASS$(_t 'ended by itself')$C_OFF" ;;
      esac
      printf '  %-34s %-18s %s · %s · %(%m-%d %H:%M)T\n' "$s" "$(role_badge "$(_kv_get "$spec" ROLE)")" \
        "$(_kv_get "$spec" AGENT)@$(_kv_get "$spec" ZONE)" "$l" "$ts"
    fi
  done < <(closed_rows)
  if [ "${1:-}" = --json ]; then printf ']\n'
  elif (( n == 0 )); then printf '  %s\n' "$(_t '(none)')"; fi
  return 0
}

_fleet_restore_all() {
  local s reason n=0 failed=0 pass
  local -a first=() rest=()
  while IFS='|' read -r _ s reason; do
    [ "$reason" = vanished ] && [ -n "$s" ] || continue
    if [ "$(_kv_get "$(closed_dir "$s")/spec.env" ROLE)" = coordinator ]; then first+=("$s"); else rest+=("$s"); fi
  done < <(closed_rows)
  # Coordinators first: their agents rejoin them. Each one in a subshell: one that fails is reported
  # and does not stop the others.
  for pass in ${first[@]+"${first[@]}"} ${rest[@]+"${rest[@]}"}; do
    if ( _fleet_restore_one "$pass" ); then n=$(( n + 1 )); else failed=$(( failed + 1 )); fi
  done
  (( n + failed )) || info_msg "$(_t 'Nothing to bring back: no session ended by itself.')"
  (( failed == 0 ))
}

_fleet_restore_one() {
  local s=$1 d spec role agent zone perm remote profile wt parent team iso base obj sid caller=${PRAMA_SESSION:-} out pid
  valid_session_name "$s" || die "$(_t "Invalid name: '%s'" "$s")"
  d=$(closed_dir "$s") spec="$d/spec.env"
  [ -f "$spec" ] || die "$(_t "Nothing saved for '%s' (prama-agent restore lists what can come back)." "$s")"
  tmx_has "$s" && die "$(_t "'%s' is already running." "$s")"
  role=$(_kv_get "$spec" ROLE executor) agent=$(_kv_get "$spec" AGENT claude) zone=$(_kv_get "$spec" ZONE)
  perm=$(_kv_get "$spec" PERM ask) remote=$(_kv_get "$spec" REMOTE 0) profile=$(_kv_get "$spec" PROFILE default)
  wt=$(_kv_get "$spec" WORKTREE) parent=$(_kv_get "$spec" PARENT operator) team=$(_kv_get "$spec" TEAM)
  iso=$(_kv_get "$spec" ISOLATE) base=$(_kv_get "$spec" BASE) obj=$(_kv_get "$spec" OBJECTIVE)
  [ "$role" = daemon ] && die "$(_t "'%s' is a daemon: its task and interval are not saved, launch it again." "$s")"
  # What was saved is data that ends up on a command line: checked like any other input.
  is_in "$agent" "${AGENTS[@]}" || die "$(_t "Agent not available: '%s'" "$agent")"
  is_in "$role" "${AVAILABLE_ROLES[@]}" || die "$(_t "Invalid role: '%s'" "$role")"
  valid_session_name "$parent" || [ "$parent" = operator ] || die "$(_t "Invalid name: '%s'" "$parent")"
  [ -z "$team" ] || valid_team_name "$team" || die "$(_t 'Invalid team name: %s' "$team")"
  # An agent brings back only an agent it launched itself, never a coordinator.
  if [ -n "$caller" ] && [ -f "$(state_file "$caller")" ]; then
    [ "$role" != coordinator ] || die "$(_t 'An agent cannot launch another coordinator.')"
    [ "$parent" = "$caller" ] || die "$(_t "'%s' was not launched by you: ask the operator." "$s")"
  fi
  # Its coordinator first: without it the agent would come back outside its team, with no role prompt.
  if [ "$parent" != operator ] && ! tmx_has "$parent"; then
    if [ -f "$(closed_dir "$parent")/spec.env" ]; then
      die "$(_t "'%s' belongs to '%s', which is not running: restore that one first (or restore --all)." "$s" "$parent")"
    fi
    warn "$(_t "Its coordinator '%s' no longer exists: '%s' comes back outside any team." "$parent" "$s")"
    parent=operator team=''
  fi
  # The conversation id the agent last reported, else the one prama gave it.
  sid=$(_kv_get "$spec" AGENT_SID "$(_kv_get "$spec" SESSION_ID)")
  [[ "$sid" =~ ^[A-Za-z0-9_-]{1,128}$ ]] || sid=''
  [ "$agent" = opencode ] && sid='continue'   # it resumes the folder's last one, it has no ids
  # Two processes must never write one conversation: an agent can outlive its session (agy ignores
  # SIGHUP once it loses the terminal).
  pid=$(_restore_live_agent "$s" "$sid")
  [ -z "$pid" ] || die "$(_t "A process (pid %s) is still using the conversation of '%s': close it first." "$pid" "$s")"
  # The folder decides which conversations a CLI can find: never restore into another one (the copy
  # stays, for when the folder is back). A worktree that is gone comes back from its branch, same path.
  local was want zdir; was=$(_kv_get "$spec" TARGET_DIR)
  zdir=$(zone_dir "$zone") || die "$(_t "Zone '%s' is not registered." "$zone")"
  if [ -n "$wt" ]; then want=$(worktree_path "$zdir" "$wt"); else want=$zdir; fi
  if [ -n "$was" ] && [ "$was" != "$want" ]; then
    die "$(_t "'%s' worked in %s and would now run in %s: its conversation would not be found." "$s" "$was" "$want")"
  fi
  # claude keeps a conversation once it got a message; before that there is nothing to resume.
  local fresh=0
  if [ -z "$sid" ] || { [ "$agent" = claude ] && ! claude_conversation_exists "$sid"; }; then fresh=1; fi
  perm_allowed "$perm" || perm=ask
  AGENT_MODEL=$(_kv_get "$spec" MODEL) AGENT_EFFORT=$(_kv_get "$spec" EFFORT) PRESET=$(_kv_get "$spec" PRESET)
  BRIEF=''; [ -f "$d/brief" ] && BRIEF=$(cat "$d/brief")
  PASS=(); [ -f "$d/args" ] && mapfile -d '' -t PASS < "$d/args"
  ONESHOT=0 PARALLEL=0 DAEMON_TASK='' DAEMON_INTERVAL=60
  out=$(RESTORE_SID=$sid RESTORE_FOR=$s PRAMA_PARENT=$parent PRAMA_TEAM=$team PRAMA_TEAM_ISOLATE=${iso:-0} PRAMA_TEAM_BASE=$base \
        launch_agent "$agent" "$zone" "$role" "$perm" "$remote" "$profile" "$wt" porcelain "$s") || exit 1
  state_set "$s" ${iso:+"ISOLATE=$iso"} ${base:+"BASE=$base"} ${obj:+"OBJECTIVE=$obj"}
  bus_event restored "$(_fleet_caller)" "$s" "${sid:-new conversation}"
  if (( fresh )); then ok "$(_t "'%s' is back with a new conversation: there was no saved one to resume." "$s")"
  else ok "$(_t "'%s' is back, in its conversation." "$s")"; fi
}

# _restore_live_agent <session> <conversation> → pid of an agent CLI still tied to them: by the id on
# its command line, or by the PRAMA_SESSION it inherited. Only agent CLIs count: a dev server the
# agent left running inherits that variable too, and it does not write the conversation.
_restore_live_agent() {
  local s=$1 sid=$2 pid f
  if [ -n "$sid" ] && [ "$sid" != continue ]; then
    pid=$(pgrep -f -- "$sid" | head -n 1)
    [ -z "$pid" ] || { printf '%s' "$pid"; return 0; }
  fi
  [ -d /proc/self ] || return 0
  while IFS= read -r f; do
    pid=${f#/proc/}; pid=${pid%%/*}
    [[ "$(cat "/proc/$pid/comm" 2>/dev/null)" =~ $AGENT_BIN_RE ]] && { printf '%s' "$pid"; return 0; }
  done < <(grep -lzxF -- "PRAMA_SESSION=$s" /proc/[0-9]*/environ 2>/dev/null)
  return 0
}

# ── Agent types of a team ───────────────────────────────────────────────────
# The coordinator decides which kinds of agents its work needs (a code executor, a guide to the
# project's CLI, a marketing assistant…) and saves each as a type: role, agent, model, effort, read-only
# or not, and a brief. `fleet spawn --type <name>` launches one. Types are data in the team's private
# state ($PRAMA_STATE_HOME/types/<zone>/<team>/<name>.env + .brief), never sourced; they hold no tools,
# MCP servers, skills or permissions above ask (presets, which the operator writes, can).
TYPE_NAME_RE='^[a-z0-9][a-z0-9-]{0,23}$'

# _type_scope [--zone Z --team T] → TY_DIR (an agent: its own team; the operator names one)
_type_scope() {
  local zone=${1:-} team=${2:-} c
  if [ -n "${PRAMA_SESSION:-}" ] && [ -f "$(state_file "$PRAMA_SESSION")" ]; then
    c=$(session_team "$PRAMA_SESSION") || die "$(_t 'Agent types belong to a team: %s is in none.' "$PRAMA_SESSION")"
    zone=$(state_get "$c" ZONE) team=$(team_name "$c")
  else
    [ -n "$zone" ] || die "$(_t 'Which team? --zone <zone> --team <team>')"
    zone=$(match_zone "$zone") || die "$(_t "Unknown zone: '%s'" "${1:-}")"
    [ -n "$team" ] || team=$PRAMA_DEFAULT_TEAM
    valid_team_name "$team" || die "$(_t 'Invalid team name: %s' "$team")"
  fi
  TY_ZONE=$zone TY_TEAM=$team
  TY_DIR="$PRAMA_STATE_HOME/types/$(slugify "$zone")/$team"
}

# type_load <name> → TY (assoc: AGENT ROLE MODEL EFFORT PERM DESCRIPTION) and TY_BRIEF; scope set before.
type_load() {
  local f=$TY_DIR/$1.env line k v
  [[ "$1" =~ $TYPE_NAME_RE ]] && [ -f "$f" ] || return 1
  declare -gA TY=()
  while IFS= read -r line || [ -n "$line" ]; do
    k=${line%%=*} v=${line#*=}
    case $k in AGENT|ROLE|MODEL|EFFORT|PERM|DESCRIPTION) TY[$k]=$v ;; esac
  done < "$f"
  TY_BRIEF=$(head -c 8000 "$TY_DIR/$1.brief" 2>/dev/null)
  return 0
}

_fleet_type() {
  local sub=${1:-list}; (( $# )) && shift
  local zone='' team='' name='' agent=claude role=assistant model='' effort='' perm=ask desc='' brief='' json=0 a
  local -a rest=()
  while (( $# )); do
    case $1 in
      --zone|-z)  zone=${2:?}; shift 2 ;;
      --team|-T)  team=${2:?}; shift 2 ;;
      --agent)    agent=${2:?}; shift 2 ;;
      --role|-O)  role=${2:?}; shift 2 ;;
      --model|-m) model=${2:?}; shift 2 ;;
      --effort)   effort=${2:?}; shift 2 ;;
      --plan)     perm=plan; shift ;;
      --ask)      perm=ask; shift ;;
      --description|-d) desc=${2:?}; shift 2 ;;
      --brief)    brief=${2:?}; shift 2 ;;
      --json)     json=1; shift ;;
      *)          rest+=("$1"); shift ;;
    esac
  done
  name=${rest[0]:-}
  _type_scope "$zone" "$team"
  case $sub in
    add|set)
      [[ "$name" =~ $TYPE_NAME_RE ]] || die "$(_t "Usage: prama-agent fleet type add <name> --role assistant|executor|reader --agent claude|agy [--model M] [--plan] --brief \"…\" (name: a-z, 0-9, -)")"
      is_in "$agent" "${AGENTS[@]}" || die "$(_t "Agent not available: '%s'" "$agent")"
      case $role in executor|reader|assistant) ;; *) die "$(_t 'A type is an executor, a reader or an assistant.')" ;; esac
      [ -z "$model" ] || valid_model "$model" || die "$(_t "Invalid model: '%s'" "$model")"
      [[ "$effort" =~ ^(|low|medium|high|xhigh|max)$ ]] || die "--effort: low|medium|high|xhigh|max"
      [ "$role" = reader ] && perm=plan
      desc=${desc//[$'\r\n']/ }
      ensure_private_dir "$PRAMA_STATE_HOME/types"; ensure_private_dir "${TY_DIR%/*}"; ensure_private_dir "$TY_DIR"
      ( umask 077
        printf 'AGENT=%s\nROLE=%s\nMODEL=%s\nEFFORT=%s\nPERM=%s\nDESCRIPTION=%s\n' "$agent" "$role" "$model" "$effort" "$perm" "${desc:0:200}" > "$TY_DIR/$name.env"
        if [ -n "$brief" ]; then printf '%s\n' "${brief:0:8000}" > "$TY_DIR/$name.brief"; else rm -f "$TY_DIR/$name.brief"; fi )
      bus_event type "$(_fleet_caller)" "$TY_ZONE/$TY_TEAM" "$name: $role $agent${model:+ $model} $perm"
      ok "$(_t "Agent type '%s' saved for team %s · %s: prama-agent fleet spawn --type %s" "$name" "$TY_ZONE" "$TY_TEAM" "$name")" ;;
    rm|remove|del)
      [[ "$name" =~ $TYPE_NAME_RE ]] && [ -f "$TY_DIR/$name.env" ] || die "$(_t "Unknown agent type: '%s'" "$name")"
      rm -f "$TY_DIR/$name.env" "$TY_DIR/$name.brief"
      ok "$(_t "Agent type '%s' removed." "$name")" ;;
    list|ls|show)
      local f n sep='' first
      (( json )) && printf '['
      (( json )) || printf ' %s%s%s\n' "$C_BOLD" "$(_t 'Agent types of team %s · %s' "$TY_ZONE" "$TY_TEAM")" "$C_OFF"
      n=0
      for f in "$TY_DIR"/*.env; do
        [ -f "$f" ] || continue
        a=$(basename "$f" .env)
        [ -z "$name" ] || [ "$a" = "$name" ] || continue
        type_load "$a" || continue
        n=$(( n + 1 ))
        if (( json )); then
          printf '%s{"name":"%s","role":"%s","agent":"%s","model":"%s","effort":"%s","perm":"%s","description":"%s","brief":"%s"}' "$sep" \
            "$a" "${TY[ROLE]:-}" "${TY[AGENT]:-}" "$(json_escape "${TY[MODEL]:-}")" "${TY[EFFORT]:-}" "${TY[PERM]:-}" \
            "$(json_escape "${TY[DESCRIPTION]:-}")" "$(json_escape "$TY_BRIEF")"
          sep=','
        else
          first=${TY_BRIEF%%$'\n'*}
          printf '  %s%-18s%s %s · %s%s · %s\n     %s%s%s\n' "$C_LIVE" "$a" "$C_OFF" "$(role_badge "${TY[ROLE]:-}")" "${TY[AGENT]:-}" \
            "${TY[MODEL]:+ ${TY[MODEL]}}" "${TY[PERM]:-ask}" "$C_MUTED" "$(truncate_cols "${TY[DESCRIPTION]:-$first}" 90)" "$C_OFF"
        fi
      done
      if (( json )); then printf ']\n'
      elif (( n == 0 )); then printf '  %s\n' "$(_t '(none yet: prama-agent fleet type add <name> --role assistant --brief "…")')"; fi ;;
    *) die "$(_t 'Usage: prama-agent fleet type [list|add|rm] …')" ;;
  esac
}

subcmd_fleet() {
  local cmd=${1:-status}
  (( $# )) && shift
  case "$cmd" in
    status|ls)      _fleet_status "$@" ;;
    spawn|new)      _fleet_spawn "$@" ;;
    kill|stop|rm)   _fleet_kill "$@" ;;
    model)          _fleet_model "$@" ;;
    edit|set)       _fleet_edit "$@" ;;
    restart)        _fleet_restart "$@" ;;
    restore|recover) _fleet_restore "$@" ;;
    agents|accounts) _fleet_agents "$@" ;;
    presets)        _fleet_presets ;;
    type|types)     _fleet_type "$@" ;;
    models)         _fleet_models "$@" ;;
    watchdog|watch) _fleet_watchdog "$@" ;;
    hooks)          _fleet_hooks "$@" ;;
    help|-h|--help) _fleet_help ;;
    *) die "$(_t "Unknown fleet subcommand: '%s' (prama-agent fleet help)" "$cmd")" ;;
  esac
}
