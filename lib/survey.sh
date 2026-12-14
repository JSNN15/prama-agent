#!/usr/bin/env bash
# lib/survey.sh — What is on this host, read without changing anything and without reading secrets
# Copyright 2026 Julian Neira Nova
# Licensed under the Apache License, Version 2.0
#
# Public API (see docs/ARCHITECTURE.md):
#   subcmd_survey    prama-agent survey [--json] [--roots "<dir> …"] [--depth N]
#   sv_bind_mounts   the bind mounts of running containers (also read by audit and zones add)
#   sv_mounts_of     which of those mounts a folder is, holds or contains
#
# Each section has its own time limit and is skipped when its tool is missing or not allowed. It never
# opens .env files (it counts them), never runs anything with sudo, and redacts credentials in cron lines
# and git remote URLs. The JSON is what the prama-survey skill reconciles with the ecosystem map.

_sv_t() { timeout "${PRAMA_SURVEY_TIMEOUT:-10}" "$@" 2>/dev/null; }

# A git remote without credentials: https://user:token@host/x → https://host/x
_sv_remote() { local r=$1; [[ "$r" =~ ^([a-z+]+://)[^/@]*@(.*)$ ]] && r="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"; printf '%s' "$r"; }

# A command line without the values of anything that looks like a credential.
_sv_redact() {
  local RT
  redact_into "$1"
  printf '%s' "$RT" | sed -E \
    -e 's#([a-z+]+://)[^/@ ]+@#\1***@#g' \
    -e 's/(^|[[:space:]])([A-Za-z_][A-Za-z0-9_]*(PASS|PASSWORD|TOKEN|SECRET|KEY|PWD|CREDENTIALS?)[A-Za-z0-9_]*)=[^[:space:]]+/\1\2=***/Ig' \
    -e 's/(--?(password|passwd|token|secret|api-key|key)[= ])[^[:space:]]+/\1***/Ig' \
    -e 's/((mysql|mysqldump|mariadb|mariadb-dump)[^|;&]*[[:space:]]-p)[^[:space:]]+/\1***/g' \
    -e 's/((^|[[:space:]])(-u|--user)([= ]+|)"[^:"]+:)[^"]*/\1***/g' \
    -e "s/((^|[[:space:]])(-u|--user)([= ]+|)'[^:']+:)[^']*/\\1***/g" \
    -e 's/((^|[[:space:]])(-u|--user)([= ]+|)[^:[:space:]"'"'"'*]+:)[^[:space:]*]+/\1***/g' \
    -e 's/(sshpass[[:space:]]+-p[[:space:]]*)("[^"]*"|'"'"'[^'"'"']*'"'"'|[^[:space:]]+)/\1***/g' \
    -e 's/(authorization:[[:space:]]*(basic|bearer|token)[[:space:]]+)[^[:space:]"'"'"']+/\1***/Ig' \
    -e 's/(cookie:[[:space:]]*)[^"'"'"']+/\1***/Ig'
}

_sv_host() {
  local os='' kernel mem cpus up
  [ -r /etc/os-release ] && os=$(. /etc/os-release 2>/dev/null; printf '%s' "${PRETTY_NAME:-}")
  kernel=$(uname -sr 2>/dev/null)
  cpus=$(nproc 2>/dev/null || echo '')
  mem=$(awk '/^MemTotal:/ {printf "%d", $2 / 1024}' /proc/meminfo 2>/dev/null)
  up=$(awk '{printf "%d", $1}' /proc/uptime 2>/dev/null)
  jq -nc --arg id "$(host_id)" --arg fqdn "$(hostname -f 2>/dev/null)" --arg os "$os" --arg kernel "$kernel" \
    --arg cpus "$cpus" --arg mem "$mem" --arg up "$up" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{id:$id, fqdn:$fqdn, os:$os, kernel:$kernel, cpus:($cpus|tonumber? // null), mem_mb:($mem|tonumber? // null),
      uptime_s:($up|tonumber? // null), surveyed_at:$at}'
}

# Who prama runs as, and what that user could do beyond its own files.
_sv_user() {
  # Group membership says what the user could reach; sudo itself is never run (it logs, and can mail root).
  local g risky=()
  for g in $(id -Gn 2>/dev/null); do
    case $g in sudo|wheel|admin|docker|lxd|libvirt|adm|disk|root) risky+=("$g") ;; esac
  done
  jq -nc --arg user "$(id -un)" --argjson uid "$(id -u)" --arg groups "$(id -Gn 2>/dev/null)" --arg risky "${risky[*]:-}" \
    '{name:$user, uid:$uid, groups:($groups|split(" ")), privileged_groups:($risky|split(" ")|map(select(. != "")))}'
}

_sv_repos() {
  local roots=$1 depth=$2 r g dir
  local -a found=()
  for r in $roots; do
    [ -d "$r" ] || continue
    while IFS= read -r -d '' g; do found+=("${g%/.git}"); done \
      < <(_sv_t find "$r" -maxdepth "$depth" \( -name node_modules -o -name vendor -o -name .cache -o -name .venv \) -prune -o -name .git -print0)
  done
  local -A seen=()
  for dir in ${found[@]+"${found[@]}"}; do
    [ -n "${seen[$dir]:-}" ] && continue
    seen[$dir]=1
    local remote branch dirty last envs stack='' docs='' w
    remote=$(_sv_remote "$(git -C "$dir" remote get-url origin 2>/dev/null)")
    branch=$(git -C "$dir" symbolic-ref --short -q HEAD 2>/dev/null)
    # --no-optional-locks: reading never takes index.lock nor rewrites the index under someone's commit.
    dirty=$(_sv_t git --no-optional-locks -C "$dir" status --porcelain 2>/dev/null | wc -l)
    last=$(git -C "$dir" log -1 --format=%cI 2>/dev/null)
    envs=$(find "$dir" -maxdepth 2 -name '.env*' -not -name '*.example' -not -name '*.sample' 2>/dev/null | wc -l)
    for w in package.json pyproject.toml requirements.txt go.mod Cargo.toml composer.json Gemfile pom.xml build.gradle \
             Dockerfile docker-compose.yml docker-compose.yaml compose.yml compose.yaml manage.py artisan; do
      [ -e "$dir/$w" ] && stack+="${stack:+ }$w"
    done
    [ -d "$dir/.github/workflows" ] && stack+="${stack:+ }github-actions"
    for w in README.md README CLAUDE.md AGENTS.md docs; do [ -e "$dir/$w" ] && docs+="${docs:+ }$w"; done
    jq -nc --arg path "$dir" --arg remote "$remote" --arg branch "$branch" --arg dirty "$dirty" --arg last "$last" \
      --arg envs "$envs" --arg stack "$stack" --arg docs "$docs" \
      '{path:$path, remote:$remote, branch:$branch, dirty_files:($dirty|tonumber? // 0), last_commit:$last,
        env_files:($envs|tonumber? // 0), stack:($stack|split(" ")|map(select(. != ""))), docs:($docs|split(" ")|map(select(. != "")))}'
  done
}

# Units of the operating system itself are noise for an ecosystem map.
_SV_BASE_UNITS='^(systemd-|dbus|cron|ssh|sshd|rsyslog|getty|serial-getty|polkit|udisks|accounts-daemon|snapd|unattended-upgrades|multipathd|networkd-dispatcher|irqbalance|user@|atd|chrony|ntp|qemu-guest-agent|cloud-|ModemManager|NetworkManager|wpa_supplicant|avahi|cups|packagekit|fwupd|thermald|upower|rtkit|lvm2|blk-availability|containerd|apparmor|ufw|setvbuf|plymouth|console-|kmod|keyboard-|finalrd|e2scrub|lxcfs|open-vm-tools|vgauth|haveged|rng-tools|smartmontools|mdmonitor|iscsid|open-iscsi|php[0-9.]*-fpm-?$)'

_sv_services() {
  command -v systemctl >/dev/null 2>&1 || return 0
  local scope line unit desc
  for scope in system user; do
    local -a sflag=(); [ "$scope" = user ] && sflag=(--user)
    while read -r unit _ _ _ desc; do
      [[ "$unit" == *.service ]] || continue
      [[ "${unit%.service}" =~ $_SV_BASE_UNITS ]] && continue
      jq -nc --arg unit "$unit" --arg scope "$scope" --arg desc "$desc" '{unit:$unit, scope:$scope, description:$desc}'
    done < <(_sv_t systemctl "${sflag[@]}" list-units --type=service --state=running --no-legend --plain --no-pager)
  done
  while read -r line; do
    [ -n "$line" ] || continue
    unit=$(grep -oE '[^ ]+\.timer' <<< "$line" | head -n1)
    local act; act=$(grep -oE '[^ ]+\.service' <<< "$line" | head -n1)
    [ -n "$unit" ] || continue
    [[ "${unit%.timer}" =~ $_SV_BASE_UNITS|^(apt-|man-db|logrotate|fstrim|motd-news|dpkg-db|update-notifier|ua-|phpsessionclean|certbot|sysstat) ]] && continue
    jq -nc --arg unit "$unit" --arg activates "$act" '{unit:$unit, scope:"timer", activates:$activates}'
  done < <(_sv_t systemctl list-timers --all --no-legend --no-pager; _sv_t systemctl --user list-timers --all --no-legend --no-pager)
}

_sv_crons() {
  local line f
  while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    [[ "$line" =~ ^[A-Za-z_]+= ]] && continue
    jq -nc --arg src "crontab:$(id -un)" --arg line "$(_sv_redact "$line")" '{source:$src, entry:$line}'
  done < <(_sv_t crontab -l)
  for f in /etc/crontab /etc/cron.d/*; do
    [ -f "$f" ] && [ -r "$f" ] || continue
    case ${f##*/} in e2scrub_all|popularity-contest|sysstat|php|.placeholder|anacron) continue ;; esac
    while IFS= read -r line; do
      [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
      [[ "$line" =~ ^[A-Za-z_]+= ]] && continue
      [[ "$line" == *run-parts* ]] && continue
      jq -nc --arg src "$f" --arg line "$(_sv_redact "$line")" '{source:$src, entry:$line}'
    done < "$f"
  done
}

_sv_containers() {
  local tool
  for tool in docker podman; do
    command -v "$tool" >/dev/null 2>&1 || continue
    _sv_t "$tool" ps --format '{{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}' </dev/null | while IFS=$'\t' read -r n i s p; do
      jq -nc --arg tool "$tool" --arg name "$n" --arg image "$i" --arg status "$s" --arg ports "$p" \
        '{tool:$tool, name:$name, image:$image, status:$status, ports:$ports}'
    done
  done
}

# sv_bind_mounts → "<tool>\t<container>\t<source>\t<destination>\t<rw>" for each bind mount of a running
# container (docker, podman): only where they come from and where they go, never the container's environment.
# Returns 2 when a container tool is installed but cannot list containers (no permission, no daemon).
sv_bind_mounts() {
  local tool rc=0
  local -a ids
  for tool in docker podman; do
    command -v "$tool" >/dev/null 2>&1 || continue
    if ! ids=$(_sv_t "$tool" ps -q </dev/null); then rc=2; continue; fi
    mapfile -t ids <<< "$ids"
    [ -n "${ids[0]:-}" ] || continue
    _sv_t "$tool" inspect --format \
      '{{$n := .Name}}{{range .Mounts}}{{if eq .Type "bind"}}{{$n}}{{"\t"}}{{.Source}}{{"\t"}}{{.Destination}}{{"\t"}}{{.RW}}{{"\n"}}{{end}}{{end}}' \
      "${ids[@]}" </dev/null | while IFS=$'\t' read -r n src dst rw; do
        [ -n "$src" ] && printf '%s\t%s\t%s\t%s\t%s\n' "$tool" "${n#/}" "$src" "$dst" "${rw:-true}"
      done
  done
  return $rc
}

# sv_mounts_of <dir> [<sv_bind_mounts output>] → "<container>\t<source>\t<destination>" for each bind mount
# that is <dir>, holds it, or lies inside it: a change in <dir> is then a change in what that container sees.
sv_mounts_of() {
  local dir m tool n src dst rw
  dir=$(readlink -f "$1" 2>/dev/null) || dir=$1
  dir=${dir%/}
  [ -n "$dir" ] || return 0
  if (( $# > 1 )); then m=$2; else m=$(sv_bind_mounts); fi
  while IFS=$'\t' read -r tool n src dst rw; do
    [ -n "$src" ] || continue
    src=${src%/}
    [ "$dir" = "$src" ] || [[ "$dir" == "$src"/* ]] || [[ "$src" == "$dir"/* ]] || continue
    printf '%s\t%s\t%s\n' "$n" "${src:-/}" "$dst"
  done <<< "$m"
  return 0
}

_sv_ports() {
  command -v ss >/dev/null 2>&1 || return 0
  _sv_t ss -ltnH | awk '{print $4}' | sort -u | while read -r a; do
    local port=${a##*:} hint=''
    case $port in
      5432) hint=postgresql ;; 3306) hint=mysql ;; 6379) hint=redis ;; 27017) hint=mongodb ;; 5672) hint=rabbitmq ;;
      9092) hint=kafka ;; 1883) hint=mqtt ;; 9200) hint=elasticsearch ;; 11211) hint=memcached ;; 80|443) hint=http ;;
      22) continue ;; 53) continue ;;
    esac
    jq -nc --arg addr "$a" --arg port "$port" --arg hint "$hint" '{address:$addr, port:($port|tonumber? // null), hint:$hint}'
  done
}

# Web server sites: names and where they send requests (config files that are readable, nothing else).
_sv_web() {
  local f
  for f in /etc/nginx/sites-enabled/* /etc/nginx/conf.d/*.conf; do
    [ -f "$f" ] && [ -r "$f" ] || continue
    awk -v f="$f" '
      /^[[:space:]]*#/ { next }
      /server_name/ { for (i = 2; i <= NF; i++) { gsub(/;/, "", $i); if ($i != "") names = names (names ? " " : "") $i } }
      /proxy_pass/  { gsub(/;/, "", $2); ups = ups (ups ? " " : "") $2 }
      /^[[:space:]]*root[[:space:]]/ { gsub(/;/, "", $2); roots = roots (roots ? " " : "") $2 }
      END { printf "nginx\t%s\t%s\t%s\t%s\n", f, names, ups, roots }' "$f"
  done
  for f in /etc/apache2/sites-enabled/*.conf /etc/httpd/conf.d/*.conf; do
    [ -f "$f" ] && [ -r "$f" ] || continue
    awk -v f="$f" '
      /^[[:space:]]*#/ { next }
      tolower($1) == "servername" || tolower($1) == "serveralias" { for (i = 2; i <= NF; i++) names = names (names ? " " : "") $i }
      tolower($1) == "proxypass" { ups = ups (ups ? " " : "") $NF }
      tolower($1) == "documentroot" { roots = roots (roots ? " " : "") $2 }
      END { printf "apache\t%s\t%s\t%s\t%s\n", f, names, ups, roots }' "$f"
  done
  f=/etc/caddy/Caddyfile
  if [ -r "$f" ]; then
    awk -v f="$f" '
      /^[[:space:]]*#/ { next }
      /^[^[:space:]].*\{[[:space:]]*$/ { s = $0; sub(/[[:space:]]*\{.*/, "", s); names = names (names ? " " : "") s }
      /reverse_proxy/ { ups = ups (ups ? " " : "") $2 }
      END { printf "caddy\t%s\t%s\t%s\t\n", f, names, ups }' "$f"
  fi
} 2>/dev/null

_sv_tools() {
  local t v
  for t in claude agy gh git docker node python3 psql mysql redis-cli; do
    command -v "$t" >/dev/null 2>&1 || continue
    v=$(_sv_t "$t" --version </dev/null | head -n1)
    jq -nc --arg tool "$t" --arg version "${v:0:80}" '{tool:$tool, version:$version}'
  done
  local gh_auth=false
  command -v gh >/dev/null 2>&1 && _sv_t gh auth status </dev/null >/dev/null && gh_auth=true
  jq -nc --argjson a "$gh_auth" '{tool:"gh-auth", version:(if $a then "signed in" else "" end)}'
}

subcmd_survey() {
  local json=0 roots=${PRAMA_SURVEY_ROOTS:-} depth=${PRAMA_SURVEY_DEPTH:-4}
  while (( $# )); do
    case $1 in
      --json) json=1 ;;
      --roots) roots=${2:-}; shift ;;
      --depth) [[ "${2:-}" =~ ^[1-9]$ ]] || die "$(_t 'Usage: prama-agent survey [--json] [--roots "<dir> …"] [--depth 1-9]')"; depth=$2; shift ;;
      *) die "$(_t 'Usage: prama-agent survey [--json] [--roots "<dir> …"] [--depth 1-9]')" ;;
    esac
    shift
  done
  [ -n "$roots" ] || roots="/opt /srv /var/www $HOME"
  local out mounts
  mounts=$(sv_bind_mounts | jq -R -s -c '[split("\n")[] | select(. != "") | split("\t") |
    {tool:.[0], container:.[1], source:.[2], destination:.[3], rw:(.[4] == "true")}]')
  out=$(jq -n -c \
    --argjson host "$(_sv_host)" --argjson user "$(_sv_user)" \
    --argjson repos "$(_sv_repos "$roots" "$depth" | jq -s -c '.')" \
    --argjson services "$(_sv_services | jq -s -c '.')" \
    --argjson crons "$(_sv_crons | jq -s -c '.')" \
    --argjson containers "$(_sv_containers | jq -s -c '.')" --argjson mounts "${mounts:-[]}" \
    --argjson ports "$(_sv_ports | jq -s -c '.')" \
    --argjson web "$(_sv_web | jq -R -s -c '[split("\n")[] | select(. != "") | split("\t") |
        {server:.[0], file:.[1], names:(.[2]|split(" ")|map(select(. != ""))), upstreams:(.[3]|split(" ")|map(select(. != ""))),
         roots:((.[4] // "")|split(" ")|map(select(. != "")))}]')" \
    --argjson tools "$(_sv_tools | jq -s -c '.')" \
    --arg roots "$roots" --arg version "$VERSION" \
    '{prama:$version, roots:($roots|split(" ")), host:$host, user:$user, repos:$repos, services:$services, crons:$crons,
      containers:($containers | map(. as $c | .mounts = [$mounts[] | select(.tool == $c.tool and .container == $c.name)
        | {source, destination, rw}])), ports:$ports, web:$web, tools:$tools}') || die "$(_t 'The survey could not be assembled.')"
  if (( json )); then printf '%s\n' "$out"; return 0; fi
  jq -r '
    "# Host \(.host.id) · surveyed \(.host.surveyed_at)",
    "",
    "\(.host.os) · \(.host.kernel) · \(.host.cpus // "?") CPU · \(.host.mem_mb // "?") MB",
    "User: \(.user.name)" + (if (.user.privileged_groups|length) > 0 then " · privileged groups: \(.user.privileged_groups|join(", "))" else "" end)
      ,
    "",
    "## Repositories (\(.repos|length))",
    (.repos[] | "- \(.path) · \(.remote // "no remote") · \(.branch // "detached")"
       + (if .dirty_files > 0 then " · \(.dirty_files) changed" else "" end)
       + (if .env_files > 0 then " · \(.env_files) .env" else "" end)
       + (if (.stack|length) > 0 then " · \(.stack|join(" "))" else "" end)
       + (if (.docs|length) == 0 then " · no docs" else "" end)),
    "",
    "## Services (\(.services|length))",
    (.services[] | "- \(.unit) [\(.scope)]" + (if .description then " \(.description)" else "" end) + (if .activates then " → \(.activates)" else "" end)),
    "",
    "## Cron (\(.crons|length))",
    (.crons[] | "- \(.entry)  (\(.source))"),
    "",
    "## Containers (\(.containers|length))",
    (.containers[] | "- \(.name) · \(.image) · \(.status)" + (if .ports != "" then " · \(.ports)" else "" end)
       + ([(.mounts // [])[] | "\n  - bind \(.source) → \(.destination)" + (if .rw then "" else " (read-only)" end)] | join(""))),
    "",
    "## Listening ports",
    (.ports[] | "- \(.address)" + (if .hint != "" then " (\(.hint))" else "" end)),
    "",
    "## Web sites",
    (.web[] | "- \(.server): \(.names|join(" "))" + (if (.upstreams|length) > 0 then " → \(.upstreams|join(" "))" else "" end)
       + (if (.roots|length) > 0 then " · root \(.roots|join(" "))" else "" end)),
    "",
    "## Tools",
    (.tools[] | select(.version != "") | "- \(.tool): \(.version)")
  ' <<< "$out"
}
