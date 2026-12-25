#!/bin/bash
# The rented build server. Needs the program hcloud with HCLOUD_TOKEN of a Hetzner project that is used for nothing else.
#   server.sh up BUILD [TAG] creates it. Exit 3: Hetzner has none free, nothing runs, try again later. Exit 4: a limit says no
#   server.sh run JOB OUT    copies the folder JOB over, starts build.sh, waits, fetches the result into OUT
#   server.sh cache OUT AGE  fetches the compiler cache in pieces, if a new copy is worth it (AGE of the saved one in days, or "none")
#   server.sh down           deletes it and makes sure that it is gone
#   server.sh sweep          deletes build servers older than SWEEP_HOURS. Exit 5: there was one, or an unknown server
#   server.sh tool           installs hcloud on a GitHub runner
# A server costs money until it is deleted; switching it off or stopping the build does not end the bill.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/config.sh"
S=${STATE_DIR:-${RUNNER_TEMP:-/tmp}/rom-server}; mkdir -p "$S"; chmod 700 "$S"
PAUSE=${PAUSE:-30}
hc() { timeout -k 5 "${HC_TIMEOUT:-300}" hcloud "$@"; }                                          # brake: hang
names() { hc server list -o noheader -o columns=name; }
s() { timeout -k 5 "${SSH_TIMEOUT:-120}" ssh $O "root@$(cat "$S/ip")" "$@"; }
O="-i $S/login -o UserKnownHostsFile=$S/known_hosts -o StrictHostKeyChecking=yes -o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=15 -o ServerAliveInterval=30"

down() {
    local i list
    for i in $(seq 1 "${DOWN_TRIES:-40}"); do
        hc server delete "$SERVER_NAME" > /dev/null 2>&1
        # only a list that was really read proves that the server is gone
        if list=$(names); then grep -qx "$SERVER_NAME" <<< "$list" || { bill; hc ssh-key delete "$SERVER_NAME" > /dev/null 2>&1; return 0; }; fi   # brake: proof
        sleep "$PAUSE"
    done
    echo "THE SERVER $SERVER_NAME MAY STILL RUN AND COST MONEY. Delete it by hand at console.hetzner.cloud." >&2; return 1; }
bill() {
    [ -f "$S/created" ] || { echo "server is gone"; return; }
    local h=$(( ($(date +%s) - $(cat "$S/created")) / 3600 + 1 )); rm "$S/created"
    echo "server is gone: $h started hour(s), about $(awk "BEGIN{printf \"%.2f\", $h * $PRICE_EUR}") EUR" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"; }

up() {
    local list place err mark why
    list=$(names) || { echo "the server list cannot be read: not starting"; return 1; }           # brake: blind
    [ -z "$list" ] || { echo "a server exists already: not starting"; return 3; }                 # brake: second
    why=$(python3 "$HERE/plan.py" may "$1" "${2:-}") || { echo "not starting: $why"; return 4; }     # brake: rerun
    rm -f "$S"/{login,host}*; ssh-keygen -q -t ed25519 -N '' -C rom -f "$S/login"; ssh-keygen -q -t ed25519 -N '' -C rom -f "$S/host"
    { echo "#cloud-config"; echo "ssh_deletekeys: true"; echo "ssh_keys:"; echo "  ed25519_private: |"; sed 's/^/    /' "$S/host"; echo "  ed25519_public: $(cat "$S/host.pub")"; } > "$S/user-data"
    hc ssh-key delete "$SERVER_NAME" > /dev/null 2>&1; hc ssh-key create --name "$SERVER_NAME" --public-key-from-file "$S/login.pub" > /dev/null || return 1
    # The start is written down before the server exists. If that fails there is no server; so starts are always counted.
    mark=$("$HERE/release.sh" started "$1") || { echo "the start cannot be written down: not starting"; return 1; }      # brake: count
    for place in $SERVER_PLACES; do
        date +%s > "$S/created"
        if err=$(hc server create --name "$SERVER_NAME" --type "$SERVER_TYPE" --image ubuntu-24.04 --location "$place" --label "$SERVER_LABEL" \
                 --ssh-key "$SERVER_NAME" --user-data-from-file "$S/user-data" 2>&1 > /dev/null); then
            hc server ip "$SERVER_NAME" > "$S/ip" && [ -s "$S/ip" ] || { down; return 1; }
            [ -z "${GITHUB_ACTIONS:-}" ] || echo "::add-mask::$(cat "$S/ip")"
            echo "$(cat "$S/ip") $(cat "$S/host.pub")" > "$S/known_hosts"; echo "server created in $place"; return 0
        fi
        echo "$place: ${err##*hcloud: }"
        if grep -qE '\((resource_unavailable|resource_limit_exceeded|placement_error|unavailable)\b' <<< "$err" && list=$(names) && [ -z "$list" ]; then rm "$S/created"; continue; fi
        # Time-out, lost connection, anything unclear: a server may exist although we were told no. It stays counted.
        down; sleep "$PAUSE"; down; return 1                                                     # brake: lost
    done
    "$HERE/release.sh" unstarted "$mark"; echo "no $SERVER_TYPE free in $SERVER_PLACES"; return 3; }

run() {
    local job=$1 out=$2 end st last='' lost=0 i; mkdir -p "$out"
    fail() { echo "$1" > "$out/failed"; echo "build failed: $1"; s 'tail -c 200000 run.log' > "$out/run.log" 2> /dev/null; return 1; }
    for i in $(seq 1 40); do s true 2> /dev/null && break; [ "$i" -lt 40 ] || { fail server; return 1; }; sleep "$((PAUSE / 2))"; done
    cp "$HERE/build.sh" "$HERE/config.sh" "$job/"
    timeout 600 rsync -a -e "ssh $O" "$job/" "root@$(cat "$S/ip"):job/" || { fail server; return 1; }
    s 'systemd-run -q --unit=rom -p OOMPolicy=continue bash /root/job/build.sh' || { fail server; return 1; }
    end=$(( $(date +%s) + MAX_WAIT_MIN * ${MINUTE:-60} ))
    while :; do
        sleep "$PAUSE"
        [ "$(date +%s)" -lt "$end" ] || { fail "too slow, it was at: $last"; return 1; }           # brake: slow
        # First "is it running", then the state: a build that ends in between has written its last state already.
        if ! st=$(s 'systemctl is-active rom || true; cat state 2> /dev/null || echo starting' 2> /dev/null); then
            lost=$((lost + 1)); [ "$lost" -lt "${MAX_LOST:-20}" ] || { fail "server does not answer"; return 1; }; continue     # brake: silent
        fi
        lost=0; [ "${st#*$'\n'}" = "$last" ] || { last=${st#*$'\n'}; echo "$(date -u +%T) $last"; }
        case $last in OK) break ;; FAILED*) fail "${last#FAILED }"; return 1 ;; esac
        case $st in active$'\n'*) ;; *) fail "died at: $last"; return 1 ;; esac                    # brake: dead
    done
    for i in 1 2 3; do timeout 1500 rsync -a --partial -e "ssh $O" "root@$(cat "$S/ip"):result/" "$out/" && (cd "$out" && sha256sum -c --quiet target_files.sha256) && return 0; sleep "$PAUSE"; done
    fail "download of the result"; return 1; }

# Pieces are made on the server and fetched 8 at a time: over a long way one connection alone is slow.
pieces() {
    cd "$1" && s "set -eo pipefail; rm -rf cc; mkdir cc; tar -cf - ccache | split -b ${PIECE:-1900M} -d - cc/ccache.tar.; cd cc; ls | xargs -P 8 -n 1 sha256sum | sort -k 2" > SHA256SUMS \
        && cut -c67- SHA256SUMS | xargs -P 8 -I{} rsync -a -e "ssh $O" "root@$(cat "$S/ip"):cc/{}" . && sha256sum -c --quiet SHA256SUMS; }
# Is a new copy of the compiler cache worth its minutes?  HIT per cent or "none", AGE in days or "none", LEFT minutes of the paid hour
wanted() {
    [ "$1" = none ] || [ "$2" = none ] || [ "$1" -lt 90 ] || [ "$2" -ge 28 ] && return 0     # without it every following build is slow
    { [ "$1" -lt 98 ] || [ "$2" -ge 14 ]; } && [ "$3" -ge 8 ]; }        # a normal build ends about 12 minutes before the hour is over
cache() {
    local out=$1 age=$2 hit left; hit=$(cat "$out/hit" 2> /dev/null || echo none); left=$(( 60 - ( ($(date +%s) - $(cat "$S/created")) / 60) % 60 ))
    echo "compiler cache: $hit % hits, saved copy $age days old, $left minutes of the paid hour left"
    wanted "$hit" "$age" "$left" || return 0
    left=$(( $(cat "$S/created") + 335 * 60 - $(date +%s) )); [ $left -lt 2100 ] || left=2100       # GitHub stops the job after 355 minutes, and the ROM comes first
    mkdir -p "$out/cache"; { [ $left -ge 600 ] && SSH_TIMEOUT=900 timeout -k 5 "${CACHE_TIMEOUT:-$left}" "$HERE/server.sh" pieces "$out/cache"; } || { rm -rf "$out/cache"; echo "compiler cache not saved, the ROM is not affected"; }
    return 0; }

tool() {
    local f=$S/hcloud.tgz
    curl -fsSL --retry 10 --retry-all-errors -o "$f" https://github.com/hetznercloud/cli/releases/download/v1.61.0/hcloud-linux-amd64.tar.gz \
        && echo "86da8a0bbff6d56ca39041e4594c2af3b50baf0971526a67669639a213b51936  $f" | sha256sum -c --quiet && sudo tar -xzf "$f" -C /usr/local/bin hcloud; }

sweep() {
    local list id name rc=0
    list=$(hc server list -o json) || { echo "the server list cannot be read"; return 1; }
    while read -r id name; do
        [ -n "$id" ] || continue; rc=5
        if [ "$name" = - ]; then echo "unknown server $id in this project: not touched"; continue; fi
        echo "build server $id is older than $SWEEP_HOURS h: deleting"; hc server delete "$id" > /dev/null || rc=1
    done < <(python3 -c '
import datetime, json, sys
key, value = sys.argv[2].split("=")
for s in json.loads(sys.argv[1]) or []:
    age = (datetime.datetime.now(datetime.timezone.utc) - datetime.datetime.fromisoformat(s["created"].replace("Z", "+00:00"))).total_seconds() / 3600
    if s["labels"].get(key) != value: print(s["id"], "-")
    elif age > float(sys.argv[3]): print(s["id"], s["name"])' "$list" "$SERVER_LABEL" "$SWEEP_HOURS")
    return $rc; }

"$@"
