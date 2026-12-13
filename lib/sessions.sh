#!/usr/bin/env bash
# lib/sessions.sh — Every Claude Code session of this user on this host (prama's or not), and the inbox
# Copyright 2026 Julian Neira Nova
# Licensed under the Apache License, Version 2.0
#
# Public API (see docs/ARCHITECTURE.md):
#   sessions_dir                          $PRAMA_STATE_HOME/sessions (0700): one <session id>.env per session
#   plugin_hook_ingest                    the `prama` plugin's hooks: payload on stdin → registry, and for
#                                         SessionStart / UserPromptSubmit the JSON Claude Code reads back
#   inbox_rows [--all]                    local sessions as JSON lines, most urgent first
#   subcmd_inbox                          prama-agent inbox [--json] [--all] [--local|--host H…] [--watch [s]]
#   host_id                               this host's name in the ecosystem (PRAMA_HOST_ID, else hostname -s)
#
# The registry is fed only by the plugin's hooks. Sessions prama started also have the health file the
# watchdog reads (health.sh); the registry is what the operator reads, for every session alike.

# States, most urgent first. JSON carries the key; the table shows the label.
#   needs    waiting for the person: a question, a permission, an input dialog
#   blocked  stopped by an error (limit, auth, credit…)
#   done     finished its turn: the person has not answered since
#   ci       waiting on CI (gh pr checks / gh run watch, in the foreground or the background)
#   bg       its turn ended with background tasks still running
#   working  in a turn
#   idle     open, nothing pending
#   gone     its process is no longer there and it never said goodbye
#   ended    closed
SESSION_STATES=(needs blocked "done" ci bg working idle gone ended)

sessions_dir() { printf '%s/sessions' "$PRAMA_STATE_HOME"; }

host_id() {
  if [ -z "${_HOST_ID:-}" ]; then
    _HOST_ID=${PRAMA_HOST_ID:-}
    [ -n "$_HOST_ID" ] || _HOST_ID=$(hostname -s 2>/dev/null || uname -n)
    _HOST_ID=${_HOST_ID//[^A-Za-z0-9._-]/}
    _HOST_ID=${_HOST_ID:-localhost}
  fi
  printf '%s' "$_HOST_ID"
}

# The claude process this hook runs under (walks up from the hook), or nothing.
_session_claude_pid() {
  [ -r "/proc/$$/stat" ] || return 0
  local pid=$$ stat comm i
  for (( i = 0; i < 10 && pid > 1; i++ )); do
    IFS= read -r stat < "/proc/$pid/stat" 2>/dev/null || return 0
    stat=${stat##*) }; stat=${stat#* }; pid=${stat%% *}
    [[ "$pid" =~ ^[0-9]+$ ]] || return 0
    IFS= read -r comm < "/proc/$pid/comm" 2>/dev/null || return 0
    [ "$comm" = claude ] && { printf '%s' "$pid"; return 0; }
  done
  return 0
}

# One line, at most N characters, without secrets.
_oneline() {
  local t=${1//[$'\n\r\t']/ } n=${2:-160} RT
  while [[ "$t" == *'  '* ]]; do t=${t//  / }; done
  t=${t# }
  redact_into "${t:0:$((n + 40))}"
  t=${RT:0:$n}
  printf '%s' "$t"
}

_ci_command() { [[ "$1" =~ (^|[[:space:];&|])(gh[[:space:]]+(pr[[:space:]]+checks|run[[:space:]]+watch)|glab[[:space:]]+ci[[:space:]]+(status|view)) ]]; }

# plugin_hook_ingest   (stdin: the hook payload). Never fails; prints only what Claude Code reads back.
plugin_hook_ingest() {
  local json; json=$(head -c 1048576)
  local -a f=()
  mapfile -d '' -t f < <(jq -j '
      def s: if . == null then "" else tostring end;
      [ (.hook_event_name|s), (.session_id|s), (.cwd|s), (.source|s), (.notification_type|s),
        (.session_title|s), (.permission_mode|s), (.error|s), (.error_details|s),
        ((.last_assistant_message // .message)|s), (.prompt|s), (.tool_input.command|s),
        ([.background_tasks[]? | select((.status // "running") == "running")] | length | s),
        ([.background_tasks[]? | select((.status // "running") == "running") | (.command // "")] | join("\n")),
        (.model|s), (.reason|s) ]
      | map(gsub("\u0000"; "")) | join("\u0000")' <<< "$json" 2>/dev/null)
  if (( ${#f[@]} < 2 )); then
    # Not JSON as a whole (a payload cut at the size limit): the event and the session are enough for
    # the state to move on after a tool call.
    local re_ev='"hook_event_name"[[:space:]]*:[[:space:]]*"([A-Za-z]+)"' re_sid='"session_id"[[:space:]]*:[[:space:]]*"([A-Za-z0-9_-]{1,80})"'
    [[ "$json" =~ $re_ev ]] || return 0; f=("${BASH_REMATCH[1]}")
    [[ "$json" =~ $re_sid ]] || return 0; f+=("${BASH_REMATCH[1]}")
    case ${f[0]} in PostToolUse|PostToolUseFailure) ;; *) return 0 ;; esac
  fi
  local ev=${f[0]} sid=${f[1]:-} cwd=${f[2]:-} src=${f[3]:-} nt=${f[4]:-} title=${f[5]:-} mode=${f[6]:-}
  local err=${f[7]:-} errd=${f[8]:-} msg=${f[9]:-} prompt=${f[10]:-} cmd=${f[11]:-} bgn=${f[12]:-0} bgcmd=${f[13]:-}
  [[ "$sid" =~ ^[A-Za-z0-9_-]{1,80}$ ]] || return 0
  local dir file now=${EPOCHSECONDS:-$(date +%s)}
  dir=$(sessions_dir)
  ensure_private_dir "$dir" || return 0
  file="$dir/$sid.env"
  local old new='' reason='' detail='' keep_detail=0
  old=$(_kv_get "$file" STATE)
  local -a kv=("TS=$now")
  case "$ev" in
    SessionStart)
      case "$src" in compact) new=${old:-working} keep_detail=1 ;; *) new=idle ;; esac
      local app='' proj='' pid
      [ -d "$cwd" ] && proj=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)
      # The folder itself first (an application can be a subfolder of a repository), then its repository.
      if declare -F eco_app_for_dir >/dev/null; then
        app=$(eco_app_for_dir "$cwd" 2>/dev/null)
        [ -n "$app" ] || [ -z "$proj" ] || app=$(eco_app_for_dir "$proj" 2>/dev/null)
      fi
      pid=$(_session_claude_pid)
      kv+=("CWD=$cwd" "PROJECT=$proj" "APP=$app" "HOST=$(host_id)" "PID=$pid" "PRAMA=${PRAMA_SESSION:-}"
           "RC=${CLAUDE_CODE_BRIDGE_SESSION_ID:-}" "MODE=$mode" "MODEL=${f[14]:-}")
      [ -n "$(_kv_get "$file" START)" ] || kv+=("START=$now")
      [ -n "$title" ] && kv+=("TITLE=$(_oneline "$title" 80)") ;;
    UserPromptSubmit)
      new=working
      kv+=("PROMPT=$(_oneline "$prompt" 120)" "MODE=$mode" "MSG=")
      [ -n "${CLAUDE_CODE_BRIDGE_SESSION_ID:-}" ] && kv+=("RC=$CLAUDE_CODE_BRIDGE_SESSION_ID")
      [ -n "$title" ] && kv+=("TITLE=$(_oneline "$title" 80)") ;;
    PreToolUse)
      _ci_command "$cmd" || return 0
      new=ci detail=$(_oneline "$cmd" 120) ;;
    PostToolUse|PostToolUseFailure)
      # After a permission was answered or CI was read, the turn goes on.
      [ "$old" = ci ] || [ "$old" = needs ] || return 0
      new=working ;;
    Notification)
      case "$nt" in
        permission_prompt) new=needs reason=permission detail=$(_oneline "$msg" 160) ;;
        elicitation_dialog|elicitation_url_dialog|agent_needs_input) new=needs reason=input detail=$(_oneline "$msg" 160) ;;
        idle_prompt) [ "$old" = working ] || return 0; new="done" ;;
        *) return 0 ;;
      esac ;;
    Stop)
      local last; last=$(_oneline "$msg" 300)
      kv+=("MSG=$last")
      if (( bgn > 0 )); then
        local c ci=0
        while IFS= read -r c; do _ci_command "$c" && ci=1; done <<< "$bgcmd"
        if (( ci )); then new=ci detail=$(_oneline "$bgcmd" 120); else new=bg detail="$bgn"; fi
      else
        # A turn that ends on a question is waiting for an answer, not done (the whole message: the
        # stored line is cut).
        local tail=${msg%"${msg##*[![:space:]]}"}
        if [[ "$tail" == *'?' ]]; then new=needs reason=question; else new="done"; fi
      fi ;;
    StopFailure)
      new=blocked reason=$(_hook_reason "$err") detail=$(_oneline "${err}${errd:+: $errd}" 160) ;;
    SessionEnd)
      new=ended detail=${f[15]:-} ;;
    *) return 0 ;;
  esac
  kv+=("STATE=$new" "REASON=$reason")
  (( keep_detail )) || kv+=("DETAIL=$detail")
  [ "$new" != "$old" ] && kv+=("SINCE=$now")
  _kv_merge "$file" "$sid" "${kv[@]}" 2>/dev/null
  chmod 600 "$file" 2>/dev/null
  _plugin_hook_reply "$ev" "$src" "$cwd" "$title" "$file" "$prompt"
  return 0
}

# What Claude Code reads back: the session's place in the ecosystem (SessionStart) and a title that
# says where it works (<app>@<host>), when the person has not named it.
_plugin_hook_reply() {
  local ev=$1 src=$2 cwd=$3 title=$4 file=$5 prompt=$6 ctx='' want='' app place
  (( ${PRAMA_SESSION_TITLES:-1} )) || title=keep
  app=$(_kv_get "$file" APP)
  local proj; proj=$(_kv_get "$file" PROJECT); proj=${proj:-${cwd:-?}}
  place="${app:-${proj##*/}}@$(host_id)"
  case "$ev" in
    SessionStart)
      [ "$src" = compact ] && return 0
      declare -F eco_context >/dev/null && ctx=$(ECO_SELF_SID=${file##*/} eco_context "${cwd:-$proj}" 2>/dev/null)
      [ -z "$title" ] && want=$place ;;
    UserPromptSubmit)
      # Our own placeholder becomes "<place> · <what was asked>"; a title the person chose stays.
      [ "$title" = "$place" ] && [ -n "$prompt" ] && want="$place · $(_oneline "$prompt" 40)" ;;
    *) return 0 ;;
  esac
  [ -n "$ctx$want" ] || return 0
  jq -nc --arg ev "$ev" --arg ctx "$ctx" --arg t "$want" \
    '{hookSpecificOutput: ({hookEventName: $ev}
       + (if $ctx != "" then {additionalContext: $ctx} else {} end)
       + (if $t != "" then {sessionTitle: $t} else {} end))}'
}

# ── Reading the registry ────────────────────────────────────────────────────
_state_rank() {
  local i
  for i in "${!SESSION_STATES[@]}"; do [ "${SESSION_STATES[$i]}" = "$1" ] && { printf '%s' "$i"; return; }; done
  printf '6'
}

# inbox_rows [--all] → one JSON object per local session, most urgent first. Ended and gone sessions
# older than two days are removed here; without --all, ended sessions are not shown.
inbox_rows() {
  local all=0 dir f now=${EPOCHSECONDS:-$(date +%s)} st pid ts
  [ "${1:-}" = --all ] && all=1
  dir=$(sessions_dir)
  [ -d "$dir" ] || return 0
  local -a lines=()
  for f in "$dir"/*.env; do
    [ -f "$f" ] || continue
    local -A r=()
    local k v
    while IFS='=' read -r k v; do [[ "$k" =~ ^[A-Z_]+$ ]] && r[$k]=$v; done < "$f"
    st=${r[STATE]:-idle} pid=${r[PID]:-} ts=${r[TS]:-0}
    if [ "$st" != ended ] && [[ "$pid" =~ ^[0-9]+$ ]] && [ -d /proc ] && [ ! -d "/proc/$pid" ]; then st=gone; fi
    if [[ "$st" == ended || "$st" == gone ]] && (( now - ts > 172800 )); then rm -f "$f" "$f.lock"; continue; fi
    [ "$st" = ended ] && (( ! all )) && continue
    lines+=("$(_state_rank "$st") $(( now - ${r[SINCE]:-$ts} )) $(jq -nc \
      --arg sid "$(basename "$f" .env)" --arg state "$st" --arg reason "${r[REASON]:-}" --arg host "${r[HOST]:-$(host_id)}" \
      --arg app "${r[APP]:-}" --arg project "${r[PROJECT]:-}" --arg cwd "${r[CWD]:-}" --arg title "${r[TITLE]:-}" \
      --arg prama "${r[PRAMA]:-}" --arg detail "${r[DETAIL]:-}" --arg msg "${r[MSG]:-}" --arg prompt "${r[PROMPT]:-}" \
      --arg rc "${r[RC]:-}" --arg mode "${r[MODE]:-}" --argjson since "${r[SINCE]:-$ts}" --argjson ts "$ts" \
      '{sid:$sid, state:$state, reason:$reason, host:$host, app:$app, project:$project, cwd:$cwd, title:$title,
        prama:$prama, detail:$detail, msg:$msg, prompt:$prompt, mode:$mode, since:$since, ts:$ts, rc:$rc,
        link:(if ($rc | test("^[A-Za-z0-9_-]{1,120}$")) then "https://claude.ai/code/" + $rc else "" end)}')")
    unset r
  done
  (( ${#lines[@]} )) || return 0
  printf '%s\n' "${lines[@]}" | sort -n -k1,1 -k2,2n | cut -d' ' -f3-
}

# Most urgent first; within a state, the most recent change first.
_INBOX_ORDER='sort_by(.since) | reverse | sort_by(.state as $s |
  ["needs","blocked","unreachable","done","ci","bg","working","idle","gone","ended"] | index($s) // 9)'

_age() {
  local s=$1
  if (( s < 60 )); then printf '%ss' "$s"
  elif (( s < 3600 )); then printf '%sm' $(( s / 60 ))
  elif (( s < 86400 )); then printf '%sh' $(( s / 3600 ))
  else printf '%sd' $(( s / 86400 )); fi
}

_state_label() {
  case "$1" in
    needs)   case "$2" in
               permission) _t 'needs you: permission' ;;
               question)   _t 'needs you: question' ;;
               *)          _t 'needs you' ;;
             esac ;;
    blocked) _t 'blocked' ;;
    done)    _t 'finished' ;;
    ci)      _t 'waiting CI' ;;
    bg)      _t 'background' ;;
    working) _t 'working' ;;
    idle)    _t 'idle' ;;
    gone)    _t 'gone' ;;
    ended)   _t 'ended' ;;
    unreachable) _t 'unreachable' ;;
    *)       printf '%s' "$1" ;;
  esac
}

_state_color() {
  case "$1" in
    needs|blocked|unreachable) printf '%s' "${C_ERR:-}" ;;
    done)    printf '%s' "${C_LIVE:-}" ;;
    ci|bg)   printf '%s' "${C_BRASS:-}" ;;
    working) printf '%s' "${C_NEON:-}" ;;
    *)       printf '%s' "${C_DIM:-}" ;;
  esac
}

# Rows from another host, over the operator's own SSH. The remote side runs one read-only command; a
# key in its authorized_keys can be held to exactly that command (docs/GUIDE.md, "Other hosts").
_inbox_remote() {
  local h=$1 out
  [[ "$h" =~ ^[A-Za-z0-9._@-]+$ ]] || return 0
  # shellcheck disable=SC2016  # expanded on the remote host
  if out=$(timeout "${PRAMA_HOSTS_TIMEOUT:-15}" ssh -o BatchMode=yes -o ConnectTimeout=5 -- "$h" \
        'PATH="$HOME/.local/bin:$PATH" prama-agent inbox --json --local' 2>/dev/null) \
     && jq -e 'type == "array"' <<< "$out" >/dev/null 2>&1; then
    # Another host's rows are data of a known shape: every field cleaned and capped, the state one of
    # ours, and the link rebuilt here from the session id rather than taken as given.
    jq -c --arg h "$h" '
      def clean($n): (. // "" | tostring | gsub("[\u0000-\u001f\u007f]"; " ") | .[0:$n]);
      .[] | select(type == "object") | {sid:(.sid|clean(80)), via:$h, host:(.host|clean(60)), app:(.app|clean(60)), project:(.project|clean(200)),
             cwd:(.cwd|clean(200)), title:(.title|clean(120)), prama:(.prama|clean(60)), detail:(.detail|clean(200)),
             msg:(.msg|clean(320)), prompt:(.prompt|clean(140)), mode:(.mode|clean(20)), reason:(.reason|clean(20)),
             state:(.state|clean(12) | if IN("needs","blocked","done","ci","bg","working","idle","gone","ended") then . else "idle" end),
             since:((.since|tonumber? | floor) // 0), ts:((.ts|tonumber? | floor) // 0), rc:(.rc|clean(120))}
      | .link = (if (.rc | test("^[A-Za-z0-9_-]{1,120}$")) then "https://claude.ai/code/" + .rc else "" end)' <<< "$out" 2>/dev/null
  else
    jq -nc --arg h "$h" --argjson now "${EPOCHSECONDS:-$(date +%s)}" '{sid:"", state:"unreachable", reason:"", host:$h, via:$h,
      app:"", project:"", cwd:"", title:"", prama:"", detail:"", msg:"", prompt:"", mode:"", since:$now, ts:$now, rc:"", link:""}'
  fi
}

# Text another host's agents wrote is data for the person, not for an agent here: an agent asking for
# the inbox gets other hosts' rows without it.
_inbox_caller_is_agent() { [ -n "${CLAUDECODE:-}" ] || [ -n "${PRAMA_SESSION:-}" ]; }

subcmd_inbox() {
  local json=0 all=0 watch='' local_only=0 h
  local -a hosts=()
  while (( $# )); do
    case $1 in
      --json) json=1 ;;
      --all|-a) all=1 ;;
      --local) local_only=1 ;;
      --host) [ -n "${2:-}" ] || die "$(_t 'Usage: prama-agent inbox [--json] [--all] [--local | --host <ssh host>…] [--watch [seconds]]')"
              hosts+=("$2"); shift ;;
      --watch|-w) watch=10; [[ "${2:-}" =~ ^[0-9]+$ ]] && { watch=$2; shift; } ;;
      *) die "$(_t 'Usage: prama-agent inbox [--json] [--all] [--local | --host <ssh host>…] [--watch [seconds]]')" ;;
    esac
    shift
  done
  (( ${#hosts[@]} )) || { (( local_only )) || read -ra hosts <<< "${PRAMA_HOSTS:-}"; }
  if [ -n "$watch" ]; then
    (( json )) && die "$(_t '--watch shows the table; use --json without it.')"
    while :; do
      local screen
      screen=$(_inbox_render "$all" ${hosts[@]+"${hosts[@]}"})
      printf '\033[H\033[2J%s\n\n %s\n' "$screen" "$(_t 'Refreshing every %ss · Ctrl+C to leave' "$watch")"
      sleep "$watch"
    done
  fi
  if (( json )); then
    _inbox_collect "$all" ${hosts[@]+"${hosts[@]}"} | jq -s -c "$_INBOX_ORDER"
    return 0
  fi
  _inbox_render "$all" ${hosts[@]+"${hosts[@]}"}
}

_inbox_collect() {
  local all=$1 h; shift
  local -a args=(); (( all )) && args=(--all)
  inbox_rows ${args[@]+"${args[@]}"}
  (( $# )) || return 0
  local tmp; tmp=$(mktemp -d) || return 0
  local i=0
  for h in "$@"; do _inbox_remote "$h" > "$tmp/$i" & i=$((i + 1)); done
  wait
  if _inbox_caller_is_agent; then
    # Only what says where a session is and what it needs: no text anyone on that host wrote.
    cat "$tmp"/* 2>/dev/null | jq -c 'def safe: gsub("[^A-Za-z0-9._@-]"; "") | .[0:60];
      {state, via, since, ts, link, sid:(.sid | safe), host:(.host | safe), app:(.app | safe),
       reason:(.reason | if IN("permission","question","input","limit","auth","credit","model","error") then . else "" end),
       project:"", cwd:"", title:"", prama:"", detail:"", msg:"", prompt:"", mode:"", rc:""}'
  else
    cat "$tmp"/* 2>/dev/null
  fi
  rm -rf "$tmp"
}

_inbox_render() {
  local all=$1; shift
  local rows now=${EPOCHSECONDS:-$(date +%s)}
  rows=$(_inbox_collect "$all" "$@" | jq -sc "$_INBOX_ORDER | .[]")
  if [ -z "$rows" ]; then
    info_msg "$(_t 'No Claude Code sessions recorded. Install the prama plugin (prama-agent plugin install) so every session reports here.')"
    return 0
  fi
  local n_need=0 n_done=0 n_ci=0 n_work=0 line st reason host where title age detail link
  printf ' %s%-22s %-12s %-24s %-6s %s%s\n' "${C_DIM:-}" "$(_t 'STATE')" "$(_t 'HOST')" "$(_t 'WHERE')" "$(_t 'AGE')" "$(_t 'WHAT')" "${C_OFF:-}"
  while IFS=$'\x1f' read -r st reason host where title age detail link; do
    case $st in needs|blocked|unreachable) n_need=$((n_need + 1)) ;; done) n_done=$((n_done + 1)) ;; ci|bg) n_ci=$((n_ci + 1)) ;; working) n_work=$((n_work + 1)) ;; esac
    printf ' %s%-22s%s %-12.12s %-24.24s %-6s %s\n' "$(_state_color "$st")" "$(_state_label "$st" "$reason")" "${C_OFF:-}" \
      "$host" "${where:-?}" "$(_age "$age")" "${title:+$title · }${detail:0:90}"
    [ -n "$link" ] && printf '   %s↳ %s%s\n' "${C_DIM:-}" "$link" "${C_OFF:-}"
  done < <(jq -r --argjson now "$now" '[.state, .reason, .host,
      (if .app != "" then .app elif .prama != "" then .prama else (.project | split("/") | last // "") end),
      .title, ($now - .since | if . < 0 then 0 else . end),
      (if .detail != "" and .state != "bg" then .detail elif .msg != "" then .msg else .prompt end),
      .link] | map(tostring | gsub("[\u0000-\u001f\u007f]"; " ")) | join("\u001f")' <<< "$rows")
  printf '\n %s\n' "$(_t '%s need you · %s finished · %s waiting · %s working' "$n_need" "$n_done" "$n_ci" "$n_work")"
}

# ── The Claude Code plugin ──────────────────────────────────────────────────
# Installed from this checkout (a local marketplace): the plugin is always the version of the
# prama-agent that answers its hooks, and installing it needs no network.
plugin_installed() {
  local f="$HOME/.claude/plugins/installed_plugins.json"
  [ -r "$f" ] && jq -e '[.. | objects | keys[]? | select(startswith("prama@"))] | length > 0' "$f" >/dev/null 2>&1
}

_claude_plain() { env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT claude "$@"; }

subcmd_plugin() {
  local sub=${1:-status}
  case $sub in
    install|update)
      command -v claude >/dev/null 2>&1 || die "$(_t 'Claude Code is not installed (claude).')"
      [ -f "$REPO_ROOT/.claude-plugin/marketplace.json" ] || die "$(_t 'This installation has no plugin (%s): update prama-agent.' "$REPO_ROOT")"
      _claude_plain plugin marketplace add "$REPO_ROOT" >/dev/null 2>&1 || _claude_plain plugin marketplace update prama-agent >/dev/null 2>&1
      if plugin_installed; then
        _claude_plain plugin update prama@prama-agent || die "$(_t 'Claude Code could not update the plugin.')"
      else
        _claude_plain plugin install prama@prama-agent --scope user || die "$(_t 'Claude Code could not install the plugin.')"
      fi
      ok "$(_t 'The prama plugin is installed for your user: sessions you start from now on report to prama-agent inbox and start with their place in the ecosystem map.')" ;;
    remove|uninstall)
      command -v claude >/dev/null 2>&1 || die "$(_t 'Claude Code is not installed (claude).')"
      _claude_plain plugin uninstall prama@prama-agent >/dev/null 2>&1 || true
      _claude_plain plugin marketplace remove prama-agent >/dev/null 2>&1 || true
      ok "$(_t 'The prama plugin was removed. Recorded sessions stay in %s until they expire.' "$(sessions_dir)")" ;;
    status)
      if plugin_installed; then ok "$(_t 'The prama plugin is installed.')"
      else warn "$(_t 'The prama plugin is not installed: prama-agent plugin install')"; fi
      local n=0 f
      for f in "$(sessions_dir)"/*.env; do [ -f "$f" ] && n=$((n + 1)); done
      info_msg "$(_t '%s sessions recorded in %s' "$n" "$(sessions_dir)")"
      plugin_installed ;;
    *) die "$(_t 'Usage: prama-agent plugin install|update|remove|status')" ;;
  esac
}
